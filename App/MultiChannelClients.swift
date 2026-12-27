import Foundation
import CryptoKit
import Security

/// 多渠道原生客户端（参考 MaYIHEI/patch scripting/express 实现，MIT）：
/// 顺丰速运、丰巢、京东（京东快递 + 订单）、拼多多（订单 + 多多驿站）、小米商城、华为商城。
/// 所有登录凭据均隔离保存于本机 Keychain，不写入共享 WebKit 存储，仅向对应官方域名发送。

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private func nonRedirectingSession() -> URLSession {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.httpCookieStorage = nil
    cfg.timeoutIntervalForRequest = 15
    return URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
}

private func md5Hex(_ text: String) -> String {
    Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

// MARK: - 顺丰速运

actor SFClient {
    static let shared = SFClient()
    private let session = carrierSession()
    private let key = "sfCookies"
    private let site = "https://www.sf-express.com"
    private let apiBase = "https://www.sf-express.com/sf-service-core-web/service"
    private let allowedDomains = ["sf-express.com"]
    private var traceCache = ExpiringCache<[TraceNode]>()
    private var detailCache = ExpiringCache<SFWaybillDetail>()

    static func accountIdentity() throws -> String? {
        guard let stored = try CookieJarStore.loadSession(key: "sfCookies"),
              !stored.cookies.isEmpty else { return nil }
        return TokenStore.digest(stored.sessionId)
    }

    func saveLogin(cookies rawCookies: [StoredCookie]) async throws {
        let filtered = CookieJarStore.filter(rawCookies, allowedDomains: allowedDomains)
        guard !filtered.isEmpty else {
            throw CarrierError.api("未获取到顺丰登录态，请确认已在官网完成登录后再点完成")
        }
        // 真实调用一次运单列表，确认登录态有效再持久化（与 sf.ts 一致）。
        var working = filtered
        do {
            _ = try await call(cookies: &working, path: "waybillList/getPaginatedWaybillList",
                               body: ["pageNo": 1, "pageSize": 20,
                                      "condition": ["dataType": 1, "supportWaybillStatusNew": true]],
                               identityForLedger: nil, retry: false)
        } catch CarrierError.sessionExpired(_) {
            throw CarrierError.api("顺丰尚未登录成功，请确认在官网看到首页/运单后再点完成")
        }
        let anchor = working.first(where: { $0.name == "loginUser" && !$0.value.isEmpty })?.value
            ?? UUID().uuidString
        try CookieJarStore.saveSession(StoredCookieSession(sessionId: "sf:" + anchor, cookies: working), key: key)
        SessionLedger.reset("sf")
        traceCache.clear()
        detailCache.clear()
    }

    func logout() throws {
        try TokenStore.clear(key: key)
        SessionLedger.reset("sf")
        traceCache.clear()
        detailCache.clear()
    }

    private func call(cookies: inout [StoredCookie], path: String, body: [String: Any]? = nil,
                      extraQuery: String = "", identityForLedger: String?, retry: Bool) async throws -> [String: Any] {
        guard let url = URL(string: "\(apiBase)/\(path)?lang=sc&region=cn&translate=sc\(extraQuery)") else {
            throw CarrierError.badResponse("顺丰")
        }
        var req = URLRequest(url: url)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("\(site)/chn/sc/waybill/list", forHTTPHeaderField: "Referer")
        req.setValue(CookieJarStore.cookieHeader(forHost: "www.sf-express.com", cookies: cookies), forHTTPHeaderField: "Cookie")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("顺丰") }
        let updated = CookieJarStore.merge(existing: cookies, from: http, url: url, allowedDomains: allowedDomains)
        if updated != cookies { cookies = updated }
        if CarrierSessionStatus.sfExpired(httpStatus: http.statusCode, code: nil, authenticated: true) {
            if let identity = identityForLedger, (try? Self.accountIdentity()) == identity {
                SessionLedger.record("sf", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("顺丰")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CarrierError.badResponse("顺丰")
        }
        let code = (json["code"] as? NSNumber)?.intValue ?? Int(CarrierJSON.str(json, "code"))
        if CarrierSessionStatus.sfExpired(httpStatus: http.statusCode, code: code, authenticated: true) {
            if let identity = identityForLedger, (try? Self.accountIdentity()) == identity {
                SessionLedger.record("sf", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("顺丰")
        }
        guard code == 0, let result = json["result"] as? [String: Any] else {
            let msg = CarrierJSON.str(json, "message", "msg")
            throw CarrierError.api("顺丰返回错误：\(msg.isEmpty ? String(code ?? http.statusCode) : msg)")
        }
        return result
    }

    private func withSession<T>(_ work: (inout [StoredCookie], String) async throws -> T) async throws -> T {
        guard var stored = try CookieJarStore.loadSession(key: key), !stored.cookies.isEmpty else {
            throw CarrierError.notLoggedIn("顺丰")
        }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("sf", identity: identity).canSync else {
            throw CarrierError.sessionExpired("顺丰")
        }
        let before = stored.cookies
        let output = try await work(&stored.cookies, identity)
        // 仅在仍为同一账号时写回轮换后的 Cookie（如 remember-me）。
        if stored.cookies != before, (try? Self.accountIdentity()) == identity {
            try? CookieJarStore.saveSession(stored, key: key)
        }
        return output
    }

    func parcels() async throws -> [ParcelItem] {
        try await withSession { cookies, identity in
            var rawItems: [[String: Any]] = []
            var seen = Set<String>()
            let first = try await call(
                cookies: &cookies, path: "waybillList/getPaginatedWaybillList",
                body: ["pageNo": 1, "pageSize": 20,
                       "condition": ["dataType": 1, "supportWaybillStatusNew": true]],
                identityForLedger: identity, retry: true)
            let firstData = CarrierJSON.list(first["data"])
            for o in firstData {
                let no = CarrierJSON.str(o, "waybillno").uppercased()
                if !no.isEmpty, seen.insert(no).inserted { rawItems.append(o) }
            }
            let totalPage = min(3, max(1, Int(CarrierJSON.str(first, "totalPage")) ?? 1))
            if totalPage >= 2 {
                for page in 2...totalPage {
                    try Task.checkCancellation()
                    try await Task.sleep(nanoseconds: 500_000_000)
                    guard let more = try? await call(
                        cookies: &cookies, path: "waybillList/getPaginatedWaybillList",
                        body: ["pageNo": page, "pageSize": 20,
                               "condition": ["dataType": 1, "supportWaybillStatusNew": true]],
                        identityForLedger: identity, retry: true) else { break }
                    let pageData = CarrierJSON.list(more["data"])
                    if pageData.isEmpty { break }
                    for o in pageData {
                        let no = CarrierJSON.str(o, "waybillno").uppercased()
                        if !no.isEmpty, seen.insert(no).inserted { rawItems.append(o) }
                    }
                }
            }
            // 未签收运单批量补查最新物流（每次最多 20 单，失败不影响列表展示）。
            let activeNos = rawItems.compactMap { SFParcelParser.parse($0) }.filter { !$0.isSigned }.map(\.mailNo)
            var routeMap: [String: [TraceNode]] = [:]
            var idx = 0
            while idx < activeNos.count {
                try Task.checkCancellation()
                let end = min(idx + 20, activeNos.count)
                let batch = Array(activeNos[idx..<end])
                idx = end
                if let res = try? await call(cookies: &cookies,
                                             path: "waybillRoute/\(batch.joined(separator: ","))/routes",
                                             identityForLedger: identity, retry: true) {
                    for entry in CarrierJSON.list(res["routes"]) {
                        let no = CarrierJSON.str(entry, "id").uppercased()
                        guard !no.isEmpty else { continue }
                        routeMap[no] = SFParcelParser.nodes(from: CarrierJSON.list(entry["routes"]))
                    }
                }
            }
            return rawItems.compactMap { item in
                let no = CarrierJSON.str(item, "waybillno").uppercased()
                return SFParcelParser.parse(item, nodes: routeMap[no] ?? [])
            }
        }
    }

    func trace(mailNo: String, force: Bool = false) async throws -> [TraceNode] {
        guard let identity = try Self.accountIdentity() else { throw CarrierError.notLoggedIn("顺丰") }
        let normalized = mailNo.uppercased()
        let cacheKey = identity + ":" + normalized
        if !force, let cached = traceCache.value(for: cacheKey) { return cached }
        let nodes: [TraceNode] = try await withSession { cookies, id in
            let res = try await call(cookies: &cookies, path: "waybillRoute/\(normalized)/routes",
                                     identityForLedger: id, retry: true)
            for entry in CarrierJSON.list(res["routes"]) {
                let parsed = SFParcelParser.nodes(from: CarrierJSON.list(entry["routes"]))
                if !parsed.isEmpty { return parsed }
            }
            return []
        }
        if !nodes.isEmpty { traceCache.insert(nodes, for: cacheKey) }
        return nodes
    }

    /// 查询顺丰运单详情（揽收时间、寄收件地址、城市线路、取件地址、费用明细及派件员信息）。
    func waybillDetail(mailNo: String, force: Bool = false) async -> SFWaybillDetail? {
        guard let identity = try? Self.accountIdentity() else { return nil }
        let normalized = mailNo.uppercased()
        let cacheKey = identity + ":" + normalized
        if !force, let cached = detailCache.value(for: cacheKey) { return cached }
        guard let info = try? await withSession({ cookies, id -> SFWaybillDetail in
            let raw = try await call(cookies: &cookies, path: "waybill/\(normalized)/detail",
                                     identityForLedger: id, retry: false)
            var detail = SFParcelParser.parseDetail(raw)
            if !detail.deliverEmpCode.isEmpty {
                let query = "&courierNo=\(StrictPercentEncoding.encode(detail.deliverEmpCode))&bno=\(StrictPercentEncoding.encode(normalized))"
                if let res = try? await call(cookies: &cookies, path: "general/emp/query",
                                             extraQuery: query, identityForLedger: id, retry: false) {
                    detail.courierName = CarrierJSON.str(res, "empName")
                    detail.courierPhone = CarrierJSON.str(res, "telPhone")
                }
            }
            return detail
        }), !info.isEmpty else { return nil }
        detailCache.insert(info, for: cacheKey)
        return info
    }
}

// MARK: - 丰巢

struct FCPendingLogin: Sendable {
    let phone: String
    let pkcs1Key: Data
    let tail: String
}

actor FCClient {
    static let shared = FCClient()
    private let session = carrierSession()
    private let host = "https://consumer.fcbox.com"
    private let opCode = "30b2718363204beeae98b7d03a75c3a4"

    static var phone: String { TokenStore.load(key: "fcPhone") }

    static func accountIdentity() throws -> String? {
        let token = try TokenStore.read(key: "fcToken")
        guard !token.isEmpty else { return nil }
        let savedKey = try TokenStore.read(key: "fcAccountKey")
        if !savedKey.isEmpty { return TokenStore.digest(savedKey) }
        let p = Self.phone
        return TokenStore.digest(p.isEmpty ? token : p)
    }

    func logout() throws {
        try TokenStore.clear(key: "fcToken")
        try? TokenStore.clear(key: "fcPhone")
        try? TokenStore.clear(key: "fcAccountKey")
        SessionLedger.reset("fc")
    }

    private func rsaEncrypt(pkcs1Key: Data, text: String) throws -> String {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        var cfError: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(pkcs1Key as CFData, attrs as CFDictionary, &cfError) else {
            throw CarrierError.api("丰巢公钥无法解析")
        }
        guard let encrypted = SecKeyCreateEncryptedData(
            secKey, .rsaEncryptionPKCS1, Data(text.utf8) as CFData, &cfError
        ) as Data? else {
            throw CarrierError.api("丰巢登录签名失败")
        }
        return encrypted.base64EncodedString()
    }

    private func request(_ path: String, query: [(String, String)], method: String = "GET",
                         auth: String? = nil, retry: Bool = false) async throws -> (body: [String: Any], authHeader: String) {
        let qs = StrictPercentEncoding.queryString(query)
        guard let url = URL(string: "\(host)\(path)\(qs.isEmpty ? "" : "?" + qs)") else {
            throw CarrierError.badResponse("丰巢")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        if let auth { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("丰巢") }
        if CarrierSessionStatus.fcExpired(httpStatus: http.statusCode, authenticated: auth != nil) {
            if let auth, (try? TokenStore.read(key: "fcToken")) == auth, let identity = try? Self.accountIdentity() {
                SessionLedger.record("fc", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("丰巢")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CarrierError.badResponse("丰巢")
        }
        let headerAuth = http.value(forHTTPHeaderField: "Authorization") ?? ""
        return (json, headerAuth)
    }

    func sendCode(phone: String) async throws -> FCPendingLogin {
        let baseQuery: [(String, String)] = [
            ("mobile", phone), ("opCode", opCode), ("nationCode", "86")
        ]
        let (first, _) = try await request("/v1/account/secureCheckMobile",
                                           query: baseQuery + [("type", "11")], method: "GET")
        let data = CarrierJSON.dict(first["data"])
        let keyOrder = CarrierJSON.str(data, "keyOrder")
        guard !keyOrder.isEmpty else {
            let reason = CarrierJSON.str(first, "msg", "message")
            throw CarrierError.api("丰巢未接受请求：\(reason.isEmpty ? "请稍后再试" : reason)")
        }
        if CarrierJSON.str(data, "needSliderCode").lowercased() == "true" {
            throw CarrierError.api("丰巢要求滑块验证，暂无法在此登录。请过几小时再试，或先使用丰巢 App。")
        }
        let keyString = keyOrder.split(separator: ",").map {
            CarrierJSON.str(data, "key" + $0.trimmingCharacters(in: .whitespaces))
        }.joined()
        guard let pkcs1 = ASN1RSAKey.pkcs1PublicKeyData(fromPEMOrBase64: keyString) else {
            throw CarrierError.api("丰巢返回的公钥格式无法识别")
        }
        let tail = CarrierJSON.str(data, "timestamp")
            + CarrierJSON.str(data, "clientIp")
            + CarrierJSON.str(data, "requestCode")
            + opCode
        let sign = try rsaEncrypt(pkcs1Key: pkcs1, text: "86\(phone)\(md5Hex("86\(phone)11\(tail)"))")
        let (sent, _) = try await request("/v1/account/secureSendCode",
                                          query: baseQuery + [
                                            ("type", "11"), ("sliderTicket", ""), ("sliderRandstr", ""), ("sign", sign)
                                          ], method: "POST")
        let ok = (sent["success"] as? Bool == true) || CarrierJSON.str(sent, "code") == CarrierJSON.str(first, "code")
        guard ok else {
            let reason = CarrierJSON.str(sent, "msg", "message")
            throw CarrierError.api("丰巢验证码发送失败：\(reason.isEmpty ? "请稍后再试" : reason)")
        }
        return FCPendingLogin(phone: phone, pkcs1Key: pkcs1, tail: tail)
    }

    func login(pending: FCPendingLogin, smsCode: String) async throws {
        let sign = try rsaEncrypt(
            pkcs1Key: pending.pkcs1Key,
            text: "86\(pending.phone)\(md5Hex("86\(pending.phone)\(smsCode)01\(pending.tail)"))"
        )
        let (body, auth) = try await request("/v1/account/secureLoginByPhone",
                                             query: [
                                                ("mobile", pending.phone), ("opCode", opCode), ("nationCode", "86"),
                                                ("verifyCode", smsCode), ("channel", "0"), ("type", "1"),
                                                ("weiXinUser", ""), ("sign", sign)
                                             ], method: "POST")
        guard !auth.isEmpty else {
            let reason = CarrierJSON.str(body, "msg", "message")
            throw CarrierError.api("丰巢登录失败：\(reason.isEmpty ? "验证码可能已过期" : reason)")
        }
        try TokenStore.save(auth, key: "fcToken")
        try TokenStore.save(pending.phone, key: "fcPhone")
        try TokenStore.save("fc:" + pending.phone, key: "fcAccountKey")
        SessionLedger.reset("fc")
    }

    func parcels() async throws -> [ParcelItem] {
        let auth = try TokenStore.read(key: "fcToken")
        guard !auth.isEmpty, let identity = try Self.accountIdentity() else {
            throw CarrierError.notLoggedIn("丰巢")
        }
        guard SessionLedger.state("fc", identity: identity).canSync else {
            throw CarrierError.sessionExpired("丰巢")
        }
        let (body, _) = try await request("/post/mobilePick/queryWaitPick",
                                          query: [("channelCode", "ANDROID_FC_APP")],
                                          method: "GET", auth: auth, retry: true)
        guard (try? TokenStore.read(key: "fcToken")) == auth else {
            throw CarrierError.api("丰巢账号已变更，请重新同步")
        }
        guard let data = body["data"] as? [String: Any] else {
            let reason = CarrierJSON.str(body, "msg", "message")
            throw CarrierError.api("丰巢未返回结果：\(reason.isEmpty ? "请稍后再试" : reason)")
        }
        return FCParcelParser.parseCabinets(CarrierJSON.list(data["cabinets"]))
    }
}

// MARK: - 京东（京东快递 + 商城订单）

struct JDTrackDetail: Sendable {
    var mailNo: String
    var company: String
    var pickupCode: String
    var station: String
    var nodes: [TraceNode]
}

actor JDClient {
    static let shared = JDClient()
    private let session = carrierSession()
    private let key = "jdCookies"
    private let allowedDomains = ["jd.com"]
    private var detailCache = ExpiringCache<JDTrackDetail>()
    private var courierCache = ExpiringCache<(name: String, phone: String)>()

    private static func orderPlace() -> [String: Any] {
        [
            "latitude": "", "longitude": "", "sdkToken": "",
            "realLatitude": 0, "realLongitude": 0, "realArea": "0_0_0_0",
            "locationAccessEnabled": false, "from": "-100"
        ]
    }

    private func orderTrackBody(orderId: String) -> [String: Any] {
        var body = Self.orderPlace()
        body["orderId"] = orderId
        body["virtual3cChildOrderId"] = ""
        body["trackExtendMap"] = [String: Any]()
        body["packageCode"] = ""
        body["bigTrack"] = "1"
        body["isDegradeToZh"] = ""
        body["showMap"] = "0"
        body["firstPackage"] = ""
        body["shareData"] = ""
        body["fromPage"] = ""
        return body
    }

    static func accountIdentity() throws -> String? {
        guard let stored = try CookieJarStore.loadSession(key: "jdCookies"),
              stored.cookies.contains(where: { $0.name == "pt_key" && !$0.value.isEmpty }) else { return nil }
        return TokenStore.digest(stored.sessionId)
    }

    func saveLogin(cookies rawCookies: [StoredCookie]) throws {
        let filtered = CookieJarStore.filter(rawCookies, allowedDomains: allowedDomains)
        guard filtered.contains(where: { $0.name == "pt_key" && !$0.value.isEmpty }) else {
            throw CarrierError.api("未检测到京东登录态（缺少 pt_key），请确认登录后看到订单页再点完成")
        }
        let anchor = filtered.first(where: { $0.name == "pt_pin" && !$0.value.isEmpty })?.value
            ?? filtered.first(where: { $0.name == "pt_key" })?.value
            ?? UUID().uuidString
        try CookieJarStore.saveSession(StoredCookieSession(sessionId: "jd:" + anchor, cookies: filtered), key: key)
        SessionLedger.reset("jd")
        detailCache.clear()
        courierCache.clear()
    }

    func logout() throws {
        try TokenStore.clear(key: key)
        SessionLedger.reset("jd")
        detailCache.clear()
        courierCache.clear()
    }

    private func loadActiveSession() throws -> (cookies: [StoredCookie], identity: String) {
        guard let stored = try CookieJarStore.loadSession(key: key),
              stored.cookies.contains(where: { $0.name == "pt_key" && !$0.value.isEmpty }) else {
            throw CarrierError.notLoggedIn("京东")
        }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("jd", identity: identity).canSync else {
            throw CarrierError.sessionExpired("京东")
        }
        return (stored.cookies, identity)
    }

    private func lopCookieHeader(_ cookies: [StoredCookie]) -> String {
        let rootOnly = cookies.filter { CookieJarStore.normalizedDomain($0.domain) == "jd.com" }
        return CookieJarStore.cookieHeader(forHost: "jd.com", cookies: rootOnly.isEmpty ? cookies : rootOnly)
    }

    private func callLOP(_ path: String, body: Any, cookies: [StoredCookie],
                         identity: String, retry: Bool) async throws -> [String: Any] {
        guard let url = URL(string: "https://lop-proxy.jd.com" + path) else {
            throw CarrierError.badResponse("京东快递")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://logistics-mrd.jd.com", forHTTPHeaderField: "Origin")
        req.setValue("https://logistics-mrd.jd.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("logistics-mrd.jd.com", forHTTPHeaderField: "LOP-DN")
        req.setValue(#"{"appid":158,"ticket_type":"m","biz":"express"}"#, forHTTPHeaderField: "AppParams")
        req.setValue(#"{"appName":"c2c","client":"m"}"#, forHTTPHeaderField: "ClientInfo")
        req.setValue(lopCookieHeader(cookies), forHTTPHeaderField: "Cookie")
        req.httpBody = try JSONSerialization.data(withJSONObject: [body])
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("京东快递") }
        if CarrierSessionStatus.jdExpired(httpStatus: http.statusCode, code: "", authenticated: true) {
            if (try? Self.accountIdentity()) == identity {
                SessionLedger.record("jd", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("京东")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CarrierError.badResponse("京东快递")
        }
        return json
    }

    private func callOrderAPI(_ functionId: String, body: [String: Any],
                              cookies: [StoredCookie], retry: Bool) async throws -> (json: [String: Any]?, httpStatus: Int) {
        guard let url = URL(string: "https://api.m.jd.com/api?appid=order&functionId=\(functionId)") else {
            return (nil, 0)
        }
        let visitor = cookies.first(where: { $0.name == "__jda" })?.value.split(separator: ".").dropFirst().first.map(String.init) ?? "unknown"
        var mergedBody: [String: Any] = [
            "externalLoginType": "1", "bizType": "2", "appType": "3", "platform": 3,
            "token": "3852b12f8c4d869b7ed3e2b3c68c9436", "tenantCode": "jgm",
            "bizModelCode": "2", "bizModeClientType": "M",
            "appVersion": "16.2.50", "businessVersion": "2612.08.02"
        ]
        for (k, v) in body { mergedBody[k] = v }
        let bodyJSON = String(data: try JSONSerialization.data(withJSONObject: mergedBody), encoding: .utf8) ?? "{}"
        let formPairs: [(String, String)] = [
            ("body", bodyJSON),
            ("t", String(Int64(Date().timeIntervalSince1970 * 1000))),
            ("client", "mSite"), ("clientVersion", "16.2.50"), ("build", "30636"),
            ("loginType", "2"), ("isBackground", "N"), ("lang", "zh_CN"),
            ("networkType", "unknown"), ("uemps", "0-0-999"),
            ("xAPIClientLanguage", "zh_CN"), ("xAPIRegion", "CN"), ("xAPITz", "Asia/Shanghai"),
            ("xAPIClientMode", "0"), ("xAPICurrency", "CNY"), ("xAPIDevice", "1"),
            ("xAPILockdownMode", "0"), ("xAPINeoType", "999"), ("xAPIOSName", "iphone"),
            ("xAPITaroBizVersion", "2612.08.02"), ("openudid", visitor), ("uuid", visitor),
            ("xAPIUserTags", "0"), ("screen", "844*390"), ("osVersion", "18.7"),
            ("xAPIScval2", "wx"), ("area", "0_0_0_0")
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://o.m.jd.com", forHTTPHeaderField: "Origin")
        req.setValue("https://o.m.jd.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(CookieJarStore.cookieHeader(forHost: "api.m.jd.com", cookies: cookies), forHTTPHeaderField: "Cookie")
        req.httpBody = Data(StrictPercentEncoding.queryString(formPairs).utf8)
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (json, status)
    }

    func parcels() async throws -> [ParcelItem] {
        let (cookies, identity) = try loadActiveSession()
        var expressPairs: [(parcel: ParcelItem, raw: [String: Any])] = []
        var expressError: Error? = nil
        do {
            var seen = Set<String>()
            for page in 1...3 {
                try Task.checkCancellation()
                if page > 1 { try await Task.sleep(nanoseconds: 500_000_000) }
                let payload: [String: Any] = [
                    "operator": "",
                    "channelInfo": ["versionRequest": 0, "orderMedium": "JD-H5", "businessEntry": "800"],
                    "baseCondition": ["searchTypeList": [1]],
                    "pageInfo": ["pageSize": 20, "pageNum": page],
                    "extendProps": ["volumeUnit": "M3", "version": 1]
                ]
                let res = try await callLOP("/order/searchOrderNew", body: payload,
                                            cookies: cookies, identity: identity, retry: true)
                let receiveData = CarrierJSON.dict(res["packageReceiveData"])
                guard let infos = receiveData["orderInfos"] as? [[String: Any]] else {
                    if page == 1 { throw CarrierError.badResponse("京东快递列表") }
                    break
                }
                var added = 0
                for info in infos {
                    if let parcel = JDParcelParser.parseExpress(info),
                       seen.insert(parcel.mailNo.uppercased()).inserted {
                        expressPairs.append((parcel, info))
                        added += 1
                    }
                }
                if infos.count < 20 || added == 0 { break }
            }
        } catch {
            try RequestCancellation.rethrowIfCancelled(error)
            if case CarrierError.sessionExpired(_) = error { throw error }
            expressError = error
        }

        // 同步京东商城订单（可补全商品图/商品名及非京东快递单号；若接口限流不阻塞京东快递结果）。
        var mallPairs: [(parcel: ParcelItem, raw: [String: Any])] = []
        var mallExpired = false
        var seenOrders = Set<String>()
        for page in 1...3 {
            try Task.checkCancellation()
            if page > 1 { try await Task.sleep(nanoseconds: 500_000_000) }
            var reqBody = Self.orderPlace()
            reqBody["fromType"] = "3"
            reqBody["page"] = String(page)
            reqBody["pagesize"] = "10"
            reqBody["newMyOrder"] = "1"
            reqBody["newUiSwitch"] = "1"
            reqBody["tabId"] = "0"
            reqBody["isDegradeToZh"] = ""
            reqBody["feedsFrequencyControl"] = ""
            reqBody["paramMap"] = [String: Any]()
            guard let resp = try? await callOrderAPI("newUserAllOrderList", body: reqBody, cookies: cookies, retry: false) else {
                break
            }
            let code = resp.json.map { CarrierJSON.str($0, "code") } ?? ""
            if CarrierSessionStatus.jdExpired(httpStatus: resp.httpStatus, code: code, authenticated: true) {
                mallExpired = true
                break
            }
            guard let json = resp.json, code == "0" else { break }
            let list = CarrierJSON.list(CarrierJSON.holder(json, key: "orderList")?["orderList"])
            var added = 0
            for raw in list {
                if let order = JDParcelParser.parseOrder(raw) {
                    let key = order.orderId ?? order.mailNo
                    if !key.isEmpty, seenOrders.insert(key).inserted {
                        mallPairs.append((order, raw))
                        added += 1
                    }
                }
            }
            if list.isEmpty || added == 0 { break }
        }

        var expressItems = expressPairs.map(\.parcel)
        var mallOrders = JDParcelParser.linkExpressAndMallOrders(expressPairs: expressPairs, mallPairs: mallPairs)

        // 优先为活跃订单、其次为近期已完成的实物订单补查物流（总计最多 5 单，单笔无物流不中断其余订单）。
        let activeCandidates = mallOrders.indices.filter {
            !mallOrders[$0].isSigned && mallOrders[$0].mailNo.isEmpty && !JDParcelParser.isLikelyVirtualOrder(mallOrders[$0])
        }
        let completedCandidates = mallOrders.indices.filter {
            mallOrders[$0].isSigned && mallOrders[$0].mailNo.isEmpty && !JDParcelParser.isLikelyVirtualOrder(mallOrders[$0])
        }
        let enrichCandidates = Array((activeCandidates + completedCandidates).prefix(5))
        var enriched = 0
        var consecutiveFailures = 0
        for i in enrichCandidates {
            guard let oid = mallOrders[i].orderId, oid.hasPrefix("jd:") else { continue }
            let numeric = String(oid.dropFirst(3))
            guard !numeric.isEmpty, numeric.allSatisfy(\.isNumber) else { continue }
            try Task.checkCancellation()
            if enriched > 0 { try await Task.sleep(nanoseconds: 500_000_000) }
            enriched += 1
            guard let resp = try? await callOrderAPI("orderTrackBusiness", body: orderTrackBody(orderId: numeric), cookies: cookies, retry: false) else {
                consecutiveFailures += 1
                if consecutiveFailures >= 2 { break }
                continue
            }
            let code = resp.json.map { CarrierJSON.str($0, "code") } ?? ""
            if CarrierSessionStatus.jdExpired(httpStatus: resp.httpStatus, code: code, authenticated: true) {
                mallExpired = true
                break
            }
            guard let json = resp.json, code == "0" else {
                consecutiveFailures += 1
                if consecutiveFailures >= 2 { break }
                continue
            }
            consecutiveFailures = 0
            let info = JDParcelParser.parseOrderTrack(from: json, excludingOrderId: numeric)
            if !info.mailNo.isEmpty { mallOrders[i].mailNo = info.mailNo }
            if !info.company.isEmpty { mallOrders[i].company = info.company }
            if !info.station.isEmpty { mallOrders[i].station = info.station }
            if !mallOrders[i].isSigned {
                if !info.pickupCode.isEmpty {
                    mallOrders[i].pickupCode = info.pickupCode
                    mallOrders[i].status = "待取件"
                    mallOrders[i].statusCode = "ARRIVED"
                }
                if !info.eta.isEmpty { mallOrders[i].eta = info.eta }
            }
            if let first = info.nodes.first {
                mallOrders[i].latest = first.text
                if !first.time.isEmpty {
                    if mallOrders[i].time.isEmpty || (first.time.count >= 16 && first.time > mallOrders[i].time) {
                        mallOrders[i].time = first.time
                    }
                    if mallOrders[i].isSigned && (mallOrders[i].signedDate.isEmpty || (first.time.count >= 16 && first.time > mallOrders[i].signedDate)) {
                        mallOrders[i].signedDate = first.time
                    }
                }
            }
        }

        // 未签收的京东快递件若缺少最新一条轨迹，最多补查 5 单以便列表展示最新动态。
        var expressEnriched = 0
        for i in expressItems.indices {
            guard expressEnriched < 5 else { break }
            guard !expressItems[i].isSigned, expressItems[i].latest.isEmpty,
                  expressItems[i].mailNo.uppercased().hasPrefix("JD") else { continue }
            try Task.checkCancellation()
            if expressEnriched > 0 { try await Task.sleep(nanoseconds: 300_000_000) }
            expressEnriched += 1
            let payload: [String: Any] = [
                "entrance": "JDAPP", "client": "2", "apiVersion": "1.0.0",
                "source": 4, "productType": 10, "waybillCode": expressItems[i].mailNo.uppercased(),
                "phoneLast4": "", "pin": ""
            ]
            if let json = try? await callLOP("/order/queryExpressTraceGroupPublicNew",
                                             body: payload, cookies: cookies, identity: identity, retry: false),
               let first = JDParcelParser.parseExpressNodes(from: json).first {
                expressItems[i].latest = first.text
                if !first.time.isEmpty { expressItems[i].time = first.time }
            }
        }

        if expressItems.isEmpty && mallOrders.isEmpty {
            if mallExpired {
                if (try? Self.accountIdentity()) == identity {
                    SessionLedger.record("jd", identity: identity, state: .expired)
                }
                throw CarrierError.sessionExpired("京东")
            }
            if let expressError { throw expressError }
        }
        return ParcelMerger.merge(cainiao: mallOrders, carriers: expressItems)
    }

    func detail(mailNo: String, orderId: String?, force: Bool = false) async throws -> JDTrackDetail {
        let (cookies, identity) = try loadActiveSession()
        let normalizedMail = JDParcelParser.normalizeWaybill(mailNo)
        let effectiveMail = normalizedMail.isEmpty
            ? mailNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            : normalizedMail
        let keyPart = effectiveMail.isEmpty ? (orderId ?? "") : effectiveMail
        let cacheKey = identity + ":" + keyPart
        if !force, let cached = detailCache.value(for: cacheKey) { return cached }

        var resolvedMail = effectiveMail
        var company = ""
        var pickupCode = ""
        var station = ""
        var nodes: [TraceNode] = []
        var lopError: Error? = nil
        var queriedLOPWaybill = ""

        let numericOrderId: String = {
            guard let oid = orderId, oid.hasPrefix("jd:") else { return "" }
            let raw = String(oid.dropFirst(3))
            return (!raw.isEmpty && raw.allSatisfy(\.isNumber)) ? raw : ""
        }()

        if resolvedMail.hasPrefix("JD") {
            queriedLOPWaybill = resolvedMail
            let payload: [String: Any] = [
                "entrance": "JDAPP", "client": "2", "apiVersion": "1.0.0",
                "source": 4, "productType": 10, "waybillCode": resolvedMail,
                "phoneLast4": "", "pin": ""
            ]
            do {
                let json = try await callLOP("/order/queryExpressTraceGroupPublicNew",
                                             body: payload, cookies: cookies, identity: identity, retry: true)
                nodes = JDParcelParser.parseExpressNodes(from: json)
            } catch {
                try RequestCancellation.rethrowIfCancelled(error)
                if case CarrierError.sessionExpired(_) = error { throw error }
                if numericOrderId.isEmpty { throw error }
                lopError = error
            }
        }

        if nodes.isEmpty && !numericOrderId.isEmpty {
            let resp = try await callOrderAPI("orderTrackBusiness", body: orderTrackBody(orderId: numericOrderId), cookies: cookies, retry: false)
            let code = resp.json.map { CarrierJSON.str($0, "code") } ?? ""
            if CarrierSessionStatus.jdExpired(httpStatus: resp.httpStatus, code: code, authenticated: true) {
                if (try? Self.accountIdentity()) == identity {
                    SessionLedger.record("jd", identity: identity, state: .expired)
                }
                throw CarrierError.sessionExpired("京东")
            }
            if let json = resp.json, code == "0" {
                let info = JDParcelParser.parseOrderTrack(from: json, excludingOrderId: numericOrderId)
                if resolvedMail.isEmpty && !info.mailNo.isEmpty { resolvedMail = info.mailNo }
                if !info.company.isEmpty { company = info.company }
                if !info.pickupCode.isEmpty { pickupCode = info.pickupCode }
                if !info.station.isEmpty { station = info.station }
                nodes = info.nodes
                if nodes.isEmpty && resolvedMail.hasPrefix("JD") && resolvedMail != queriedLOPWaybill {
                    let payload: [String: Any] = [
                        "entrance": "JDAPP", "client": "2", "apiVersion": "1.0.0",
                        "source": 4, "productType": 10, "waybillCode": resolvedMail,
                        "phoneLast4": "", "pin": ""
                    ]
                    if let lopJson = try? await callLOP("/order/queryExpressTraceGroupPublicNew",
                                                        body: payload, cookies: cookies, identity: identity, retry: true) {
                        nodes = JDParcelParser.parseExpressNodes(from: lopJson)
                    }
                }
            } else {
                let msg = resp.json.map { CarrierJSON.str($0, "msg", "message", "echo", "errorMessage") } ?? ""
                let detailText = !msg.isEmpty ? msg : (!code.isEmpty ? "code \(code)" : "HTTP \(resp.httpStatus)")
                throw CarrierError.api("京东物流查询失败（\(detailText)）")
            }
        }

        if nodes.isEmpty, let lopError { throw lopError }
        let result = JDTrackDetail(mailNo: resolvedMail, company: company, pickupCode: pickupCode, station: station, nodes: nodes)
        if !result.nodes.isEmpty || !result.mailNo.isEmpty { detailCache.insert(result, for: cacheKey) }
        return result
    }

    func trace(mailNo: String, orderId: String?, force: Bool = false) async throws -> [TraceNode] {
        try await detail(mailNo: mailNo, orderId: orderId, force: force).nodes
    }

    func courierDetail(mailNo: String) async -> (name: String, phone: String)? {
        guard mailNo.uppercased().hasPrefix("JD"),
              let (cookies, identity) = try? loadActiveSession() else { return nil }
        let normalized = mailNo.uppercased()
        let cacheKey = identity + ":" + normalized
        if let cached = courierCache.value(for: cacheKey) { return cached }
        guard let json = try? await callLOP("/order/queryStaffInfoFromTrace",
                                            body: ["waybillCode": normalized, "pin": ""],
                                            cookies: cookies, identity: identity, retry: false) else { return nil }
        let data = CarrierJSON.dict(json["data"])
        let name = CarrierJSON.str(data, "staffName")
        let phone = CarrierJSON.str(data, "phone")
        guard !name.isEmpty || !phone.isEmpty else { return nil }
        let result = (name, phone)
        courierCache.insert(result, for: cacheKey)
        return result
    }
}

// MARK: - 拼多多（订单 + 多多驿站）

actor PDDClient {
    static let shared = PDDClient()
    private let session = carrierSession()
    private let key = "pddCookies"
    private let base = "https://mobile.yangkeduo.com"
    private let allowedDomains = ["yangkeduo.com", "pinduoduo.com"]
    private var traceCache = ExpiringCache<[TraceNode]>()

    static func accountIdentity() throws -> String? {
        guard let stored = try CookieJarStore.loadSession(key: "pddCookies"),
              stored.cookies.contains(where: { $0.name.caseInsensitiveCompare("PDDAccessToken") == .orderedSame && !$0.value.isEmpty }) else { return nil }
        return TokenStore.digest(stored.sessionId)
    }

    private static func normalizeCookies(_ cookies: [StoredCookie]) -> [StoredCookie] {
        var ordered: [StoredCookie] = []
        var explicitToken = false
        for var cookie in cookies {
            let lower = cookie.name.lowercased()
            if ["pddaccesstoken", "accesstoken", "access_token", "access-token"].contains(lower) {
                cookie.name = "PDDAccessToken"
            } else if ["pdd_user_id", "pdduid", "pdduserid", "pdd-user-id"].contains(lower) {
                cookie.name = "pdd_user_id"
            }
            if cookie.name == "PDDAccessToken" {
                let isExplicit = (lower == "pddaccesstoken")
                if let idx = ordered.firstIndex(where: { $0.name == "PDDAccessToken" }) {
                    let existingOnYkd = CookieJarStore.host("mobile.yangkeduo.com", matchesDomain: ordered[idx].domain)
                    let incomingOnYkd = CookieJarStore.host("mobile.yangkeduo.com", matchesDomain: cookie.domain)
                    if (isExplicit && !explicitToken) || (isExplicit == explicitToken && (incomingOnYkd || !existingOnYkd)) {
                        ordered[idx] = cookie
                        if isExplicit { explicitToken = true }
                    }
                } else {
                    ordered.append(cookie)
                    explicitToken = isExplicit
                }
            } else if let idx = ordered.firstIndex(where: { $0.name == cookie.name && CookieJarStore.normalizedDomain($0.domain) == CookieJarStore.normalizedDomain(cookie.domain) }) {
                ordered[idx] = cookie
            } else {
                ordered.append(cookie)
            }
        }
        return ordered
    }

    private static func cookieValue(_ cookies: [StoredCookie], name: String) -> String {
        if let exact = cookies.first(where: { $0.name == name && !$0.value.isEmpty })?.value {
            return exact
        }
        return cookies.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame && !$0.value.isEmpty })?.value ?? ""
    }

    /// 优先发送 yangkeduo.com 域 Cookie，缺失字段兼容补发 pinduoduo.com 域 Cookie，避免跨子域漏带登录态。
    private static func pddCookieHeader(_ cookies: [StoredCookie]) -> String {
        let now = Date()
        var chosen: [String: String] = [:]
        var order: [String] = []
        func collect(forHost host: String, overwrite: Bool) {
            for cookie in cookies {
                guard !cookie.name.isEmpty, !cookie.value.isEmpty, cookie.value != "EXPIRED" else { continue }
                if let exp = cookie.expiresAt, exp <= now { continue }
                guard CookieJarStore.host(host, matchesDomain: cookie.domain) else { continue }
                if chosen[cookie.name] == nil {
                    order.append(cookie.name)
                    chosen[cookie.name] = cookie.value
                } else if overwrite {
                    chosen[cookie.name] = cookie.value
                }
            }
        }
        collect(forHost: "mobile.yangkeduo.com", overwrite: true)
        collect(forHost: "api.pinduoduo.com", overwrite: false)
        return order.compactMap { name in chosen[name].map { "\(name)=\($0)" } }.joined(separator: "; ")
    }

    func saveLogin(cookies rawCookies: [StoredCookie]) throws {
        let filtered = Self.normalizeCookies(CookieJarStore.filter(rawCookies, allowedDomains: allowedDomains))
        let token = Self.cookieValue(filtered, name: "PDDAccessToken")
        guard !token.isEmpty else {
            throw CarrierError.api("未检测到拼多多登录态（缺少 PDDAccessToken），请确认登录后看到订单页再点完成")
        }
        let uid = Self.cookieValue(filtered, name: "pdd_user_id")
        let anchor = uid.isEmpty ? token : uid
        try CookieJarStore.saveSession(StoredCookieSession(sessionId: "pdd:" + anchor, cookies: filtered), key: key)
        SessionLedger.reset("pdd")
        traceCache.clear()
    }

    func savePastedCookie(_ text: String) throws {
        let parsed = PastedCookieParser.parsePDD(text)
        guard parsed.contains(where: { $0.name == "PDDAccessToken" && !$0.value.isEmpty }) else {
            let foundNames = parsed.map(\.name).prefix(6)
            if !foundNames.isEmpty {
                throw CarrierError.api(
                    "未检测到 PDDAccessToken（已识别字段：\(foundNames.joined(separator: "、"))）。注意：PDDAccessToken 为 HttpOnly Cookie，浏览器控制台 document.cookie 不包含它，请从抓包工具请求头（Cookie / AccessToken）或浏览器开发者工具 Network/Application 中复制。"
                )
            }
            throw CarrierError.api(
                "未能识别有效的拼多多 Cookie（缺少 PDDAccessToken）。支持粘贴请求头 Cookie、AccessToken、Set-Cookie、cURL、JSON（Cookie-Editor 等）、Netscape 或单独的 PDDAccessToken 值。"
            )
        }
        let cookies = parsed.map {
            StoredCookie(name: $0.name, value: $0.value, domain: ".yangkeduo.com", path: "/", isSecure: true, isHTTPOnly: true)
        }
        try saveLogin(cookies: cookies)
    }

    func logout() throws {
        try TokenStore.clear(key: key)
        SessionLedger.reset("pdd")
        traceCache.clear()
    }

    private func loadActiveSession() throws -> (cookies: [StoredCookie], identity: String) {
        guard let stored = try CookieJarStore.loadSession(key: key),
              !Self.cookieValue(stored.cookies, name: "PDDAccessToken").isEmpty else {
            throw CarrierError.notLoggedIn("拼多多")
        }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("pdd", identity: identity).canSync else {
            throw CarrierError.sessionExpired("拼多多")
        }
        return (stored.cookies, identity)
    }

    private func fetchPageData(_ path: String, cookies: [StoredCookie], identity: String) async throws -> [String: Any]? {
        guard let url = URL(string: base + path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("\(base)/", forHTTPHeaderField: "Referer")
        req.setValue(Self.pddCookieHeader(cookies), forHTTPHeaderField: "Cookie")
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: true)
        try Task.checkCancellation()
        if let http = resp as? HTTPURLResponse {
            if CarrierSessionStatus.pddExpired(httpStatus: http.statusCode, code: "", authenticated: true)
                || (http.url?.path.lowercased().contains("/login") == true) {
                if (try? Self.accountIdentity()) == identity {
                    SessionLedger.record("pdd", identity: identity, state: .expired)
                }
                throw CarrierError.sessionExpired("拼多多")
            }
        }
        guard let html = String(data: data, encoding: .utf8) else { return nil }
        if let raw = HTMLJSONExtractor.extract(from: html, markerPattern: #"window\.rawData\s*="#) {
            return raw
        }
        if let next = HTMLJSONExtractor.extract(from: html, markerPattern: #"id="__NEXT_DATA__""#) {
            let props = CarrierJSON.dict(next["props"])
            let pageProps = CarrierJSON.dict(props["pageProps"])
            return CarrierJSON.dict(pageProps["initialState"])
        }
        return nil
    }

    private func callProxyAPI(_ path: String, body: [String: Any], cookies: [StoredCookie],
                              identity: String, retry: Bool) async throws -> (json: [String: Any]?, errorDetail: String?) {
        let uidRaw = Self.cookieValue(cookies, name: "pdd_user_id")
        let uid = uidRaw.isEmpty ? "0" : uidRaw
        let token = Self.cookieValue(cookies, name: "PDDAccessToken")
        guard let url = URL(string: "\(base)/proxy/api/api/\(path)?pdduid=\(StrictPercentEncoding.encode(uid))") else {
            return (nil, nil)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue(base, forHTTPHeaderField: "Origin")
        req.setValue("\(base)/orders.html", forHTTPHeaderField: "Referer")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "AccessToken")
        req.setValue(Self.pddCookieHeader(cookies), forHTTPHeaderField: "Cookie")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { return (nil, nil) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = json.map { CarrierJSON.str($0, "error_code", "errorCode") } ?? ""
        if CarrierSessionStatus.pddExpired(httpStatus: http.statusCode, code: code, authenticated: true) {
            if (try? Self.accountIdentity()) == identity {
                SessionLedger.record("pdd", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("拼多多")
        }
        guard let json, code.isEmpty || code == "0" else {
            let msg = json.map { CarrierJSON.str($0, "error_msg", "errorMsg", "message", "msg") } ?? ""
            let detail: String
            if !code.isEmpty || !msg.isEmpty {
                detail = [code.isEmpty ? "" : "错误码 \(code)", msg].filter { !$0.isEmpty }.joined(separator: " ")
            } else {
                detail = "HTTP \(http.statusCode)"
            }
            return (nil, detail)
        }
        return (json, nil)
    }

    func parcels() async throws -> [ParcelItem] {
        let (cookies, identity) = try loadActiveSession()
        var orders: [ParcelItem] = []
        var seen = Set<String>()
        var offset = ""
        var gotOrdersResponse = false
        var lastErrorDetail = ""

        for page in 1...3 {
            try Task.checkCancellation()
            if page > 1 { try await Task.sleep(nanoseconds: 500_000_000) }
            var json: [String: Any]? = nil
            if page == 1 {
                json = try await fetchPageData("/orders.html", cookies: cookies, identity: identity)
                if let j = json, PDDParcelParser.extractOrders(from: j).isEmpty { json = nil }
            }
            if json == nil {
                var body: [String: Any] = [
                    "type": "all", "page": page, "size": 20,
                    "origin_host_name": "mobile.yangkeduo.com", "scene": "order_list_h5"
                ]
                if !offset.isEmpty { body["offset"] = offset }
                let proxy = try await callProxyAPI("aristotle/order_list_v4", body: body,
                                                   cookies: cookies, identity: identity, retry: true)
                json = proxy.json
                if let err = proxy.errorDetail, !err.isEmpty { lastErrorDetail = err }
            }
            guard let json else { break }
            gotOrdersResponse = true
            let rawList = PDDParcelParser.extractOrders(from: json)
            var added = 0
            for raw in rawList {
                if let parcel = PDDParcelParser.parseOrder(raw) {
                    let key = parcel.orderId ?? parcel.mailNo
                    if !key.isEmpty, seen.insert(key).inserted {
                        orders.append(parcel)
                        added += 1
                    }
                }
            }
            if let last = rawList.last {
                let nextOffset = CarrierJSON.str(last, "offset")
                offset = nextOffset.isEmpty ? CarrierJSON.str(last, "order_sn", "orderSn") : nextOffset
            }
            if rawList.isEmpty || added == 0 { break }
        }

        // 读取多多驿站待取件（含取件码和驿站名）。
        var stations: [ParcelItem] = []
        var gotStationsResponse = false
        if let pageJson = try? await fetchPageData("/mdkd/package", cookies: cookies, identity: identity),
           CarrierJSON.holder(pageJson, key: "combine_list") != nil {
            gotStationsResponse = true
            stations = PDDParcelParser.parseStations(from: pageJson)
        } else if let apiResp = try? await callProxyAPI("express_trackbox/station/package", body: [:],
                                                        cookies: cookies, identity: identity, retry: false) {
            if let apiJson = apiResp.json {
                gotStationsResponse = true
                stations = PDDParcelParser.parseStations(from: apiJson)
            } else if lastErrorDetail.isEmpty, let err = apiResp.errorDetail {
                lastErrorDetail = err
            }
        }

        guard gotOrdersResponse || gotStationsResponse else {
            let suffix = lastErrorDetail.isEmpty ? "" : "（\(lastErrorDetail)）"
            throw CarrierError.api("拼多多未返回订单或驿站数据，可能触发安全验证或登录已失效\(suffix)")
        }

        // 活跃订单补查运单号和最新物流（最多 5 单，间隔 500ms）。
        var enriched = 0
        for i in orders.indices {
            guard enriched < 5 else { break }
            let item = orders[i]
            guard !item.isSigned, item.mailNo.isEmpty, item.statusCode != "WAIT_SEND",
                  let oid = item.orderId, oid.hasPrefix("pdd:") else { continue }
            let sn = String(oid.dropFirst(4))
            try Task.checkCancellation()
            if enriched > 0 { try await Task.sleep(nanoseconds: 500_000_000) }
            enriched += 1
            guard let json = try? await fetchPageData(
                "/goods_express.html?order_sn=\(StrictPercentEncoding.encode(sn))",
                cookies: cookies, identity: identity
            ) else { continue }
            let info = PDDParcelParser.parseExpressPage(from: json)
            if !info.mailNo.isEmpty { orders[i].mailNo = info.mailNo }
            if !info.company.isEmpty { orders[i].company = info.company }
            if !info.courierName.isEmpty { orders[i].courierName = info.courierName }
            if !info.courierPhone.isEmpty { orders[i].postmanMobile = info.courierPhone }
            if !info.eta.isEmpty { orders[i].eta = info.eta }
            if !info.pickupCode.isEmpty {
                orders[i].pickupCode = info.pickupCode
                orders[i].status = "待取件"
                orders[i].statusCode = "ARRIVED"
            }
            if let first = info.nodes.first {
                orders[i].latest = first.text
                if !first.time.isEmpty { orders[i].time = first.time }
                if PickupTextExtractor.isWaitingAtStation(first.text) && !orders[i].isSigned {
                    orders[i].status = "待取件"
                    orders[i].statusCode = "ARRIVED"
                    if orders[i].pickupCode.isEmpty { orders[i].pickupCode = PickupTextExtractor.pickupCode(in: first.text) }
                    if orders[i].station.isEmpty { orders[i].station = PickupTextExtractor.station(in: first.text) }
                }
            }
        }
        return ParcelMerger.merge(cainiao: orders, carriers: stations)
    }

    func trace(orderId: String, force: Bool = false) async throws -> [TraceNode] {
        let (cookies, identity) = try loadActiveSession()
        guard orderId.hasPrefix("pdd:") else { return [] }
        let sn = String(orderId.dropFirst(4))
        let cacheKey = identity + ":" + sn
        if !force, let cached = traceCache.value(for: cacheKey) { return cached }
        guard let json = try await fetchPageData(
            "/goods_express.html?order_sn=\(StrictPercentEncoding.encode(sn))",
            cookies: cookies, identity: identity
        ) else { return [] }
        let nodes = PDDParcelParser.parseExpressPage(from: json).nodes
        if !nodes.isEmpty { traceCache.insert(nodes, for: cacheKey) }
        return nodes
    }
}

// MARK: - 小米商城

actor MiStoreClient {
    static let shared = MiStoreClient()
    private let session = carrierSession()
    private let redirectSession = nonRedirectingSession()
    private let key = "miCookies"
    private let siteDomains = ["mi.com"]
    private let allDomains = ["mi.com", "xiaomi.com"]
    private var traceCache = ExpiringCache<[TraceNode]>()

    static func accountIdentity() throws -> String? {
        guard let stored = try CookieJarStore.loadSession(key: "miCookies"),
              stored.cookies.contains(where: { $0.name == "serviceToken" && CookieJarStore.host($0.domain, in: ["mi.com"]) }) else {
            return nil
        }
        return TokenStore.digest(stored.sessionId)
    }

    func saveLogin(cookies rawCookies: [StoredCookie]) throws {
        let filtered = CookieJarStore.filter(rawCookies, allowedDomains: allDomains)
        guard filtered.contains(where: { $0.name == "serviceToken" && CookieJarStore.host($0.domain, in: siteDomains) }) else {
            throw CarrierError.api("未检测到小米商城登录态（缺少 serviceToken），请确认登录后看到订单页再点完成")
        }
        let anchor = filtered.first(where: { ["userId", "cUserId"].contains($0.name) && !$0.value.isEmpty })?.value
            ?? UUID().uuidString
        try CookieJarStore.saveSession(StoredCookieSession(sessionId: "mi:" + anchor, cookies: filtered), key: key)
        SessionLedger.reset("mi")
        traceCache.clear()
    }

    func logout() throws {
        try TokenStore.clear(key: key)
        SessionLedger.reset("mi")
        traceCache.clear()
    }

    private func post(_ path: String, body: [(String, String)], cookies: inout [StoredCookie], retry: Bool) async throws -> [String: Any] {
        guard let url = URL(string: "https://m.mi.com/v1/miorder/" + path) else {
            throw CarrierError.badResponse("小米商城")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.mi.com", forHTTPHeaderField: "Origin")
        req.setValue("https://m.mi.com/", forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("channel/mishop platform/mishop.m", forHTTPHeaderField: "X-User-Agent")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(CookieJarStore.cookieHeader(forHost: "m.mi.com", cookies: cookies), forHTTPHeaderField: "Cookie")
        let fullBody = [("client_id", "180100031051"), ("channel_id", ""), ("webp", "1")] + body
        req.httpBody = Data(StrictPercentEncoding.queryString(fullBody).utf8)
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("小米商城") }
        cookies = CookieJarStore.merge(existing: cookies, from: http, url: url, allowedDomains: allDomains)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CarrierError.badResponse("小米商城")
        }
        return json
    }

    /// 商城 serviceToken 到期时通过小米账号中心 SSO 自动续期（最多 6 跳，仅限 mi.com / xiaomi.com）。
    private func renewSSO(cookies: inout [StoredCookie]) async -> Bool {
        guard cookies.contains(where: { $0.name == "passToken" && !$0.value.isEmpty }) else { return false }
        var current = "https://m.mi.com/v1/authorize/sso?client_id=180100031051&callback="
            + StrictPercentEncoding.encode("https://m.mi.com/order/list")
        var renewed = false
        for _ in 0..<6 {
            guard let url = URL(string: current), let host = url.host,
                  CookieJarStore.host(host, in: allDomains) else { break }
            var req = URLRequest(url: url)
            req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://m.mi.com/order/list", forHTTPHeaderField: "Referer")
            req.setValue(CookieJarStore.cookieHeader(forHost: host, cookies: cookies), forHTTPHeaderField: "Cookie")
            guard let (_, resp) = try? await redirectSession.data(for: req),
                  let http = resp as? HTTPURLResponse else { break }
            let before = cookies
            cookies = CookieJarStore.merge(existing: cookies, from: http, url: url, allowedDomains: allDomains)
            let newServiceToken = cookies.first {
                $0.name == "serviceToken" && CookieJarStore.host($0.domain, in: siteDomains) && !before.contains($0)
            }
            if newServiceToken != nil { renewed = true; break }
            guard let location = http.value(forHTTPHeaderField: "Location"), !location.isEmpty else { break }
            current = URL(string: location, relativeTo: url)?.absoluteString ?? ""
        }
        return renewed
    }

    private func ask(_ path: String, body: [(String, String)], cookies: inout [StoredCookie],
                     identity: String, retry: Bool) async throws -> [String: Any] {
        var json = try await post(path, body: body, cookies: &cookies, retry: retry)
        if CarrierJSON.str(json, "code") == "10001002" {
            if await renewSSO(cookies: &cookies) {
                json = try await post(path, body: body, cookies: &cookies, retry: false)
            }
        }
        let code = CarrierJSON.str(json, "code")
        if CarrierSessionStatus.miExpired(httpStatus: 200, code: code, authenticated: true) {
            if (try? Self.accountIdentity()) == identity {
                SessionLedger.record("mi", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("小米商城")
        }
        return json
    }

    func parcels() async throws -> [ParcelItem] {
        guard var stored = try CookieJarStore.loadSession(key: key),
              stored.cookies.contains(where: { $0.name == "serviceToken" && CookieJarStore.host($0.domain, in: siteDomains) }) else {
            throw CarrierError.notLoggedIn("小米商城")
        }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("mi", identity: identity).canSync else {
            throw CarrierError.sessionExpired("小米商城")
        }
        let before = stored.cookies
        var orders: [ParcelItem] = []
        var seen = Set<String>()
        for page in 1...3 {
            try Task.checkCancellation()
            if page > 1 { try await Task.sleep(nanoseconds: 500_000_000) }
            let params = page > 1 ? [("type", ""), ("pageindex", String(page))] : [("type", "")]
            let json = try await ask("order_list", body: params, cookies: &stored.cookies, identity: identity, retry: true)
            let data = CarrierJSON.dict(json["data"])
            guard let list = data["list"] as? [[String: Any]] else {
                if page == 1 {
                    let msg = CarrierJSON.str(json, "description", "info")
                    throw CarrierError.api("小米商城未返回订单列表：\(msg.isEmpty ? "请稍后再试" : msg)")
                }
                break
            }
            var added = 0
            for raw in list {
                if let parcel = StoreParcelParser.parseMiOrder(raw),
                   let oid = parcel.orderId, seen.insert(oid).inserted {
                    orders.append(parcel)
                    added += 1
                }
            }
            if list.isEmpty || added == 0 { break }
        }
        // 为活跃订单补查运单号和最新物流（最多 6 单），便于与顺丰/菜鸟去重合并。
        var enriched = 0
        for i in orders.indices {
            guard enriched < 6 else { break }
            guard !orders[i].isSigned, let oid = orders[i].orderId, oid.hasPrefix("mi:") else { continue }
            try Task.checkCancellation()
            if enriched > 0 { try await Task.sleep(nanoseconds: 400_000_000) }
            enriched += 1
            let rawId = String(oid.dropFirst(3))
            guard let detail = try? await ask("order_view", body: [("order_id", rawId)],
                                              cookies: &stored.cookies, identity: identity, retry: false) else { continue }
            let info = StoreParcelParser.parseMiDetail(detail)
            if !info.mailNo.isEmpty { orders[i].mailNo = info.mailNo }
            if !info.company.isEmpty { orders[i].company = info.company }
            if let first = info.nodes.first {
                orders[i].latest = first.text
                if !first.time.isEmpty { orders[i].time = first.time }
                if PickupTextExtractor.isWaitingAtStation(first.text) && !orders[i].isSigned {
                    orders[i].status = "待取件"
                    orders[i].statusCode = "ARRIVED"
                    orders[i].pickupCode = PickupTextExtractor.pickupCode(in: first.text)
                    orders[i].station = PickupTextExtractor.station(in: first.text)
                }
            }
        }
        if stored.cookies != before, (try? Self.accountIdentity()) == identity {
            try? CookieJarStore.saveSession(stored, key: key)
        }
        return orders
    }

    func trace(orderId: String, force: Bool = false) async throws -> [TraceNode] {
        guard var stored = try CookieJarStore.loadSession(key: key), orderId.hasPrefix("mi:") else { return [] }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("mi", identity: identity).canSync else { throw CarrierError.sessionExpired("小米商城") }
        let rawId = String(orderId.dropFirst(3))
        let cacheKey = identity + ":" + rawId
        if !force, let cached = traceCache.value(for: cacheKey) { return cached }
        let detail = try await ask("order_view", body: [("order_id", rawId)],
                                   cookies: &stored.cookies, identity: identity, retry: true)
        let nodes = StoreParcelParser.parseMiDetail(detail).nodes
        if !nodes.isEmpty { traceCache.insert(nodes, for: cacheKey) }
        return nodes
    }
}

// MARK: - 华为商城

actor HWStoreClient {
    static let shared = HWStoreClient()
    private let session = carrierSession()
    private let key = "hwCookies"
    private let siteDomains = ["vmall.com"]
    private let allDomains = ["vmall.com", "huawei.com"]
    private var traceCache = ExpiringCache<[TraceNode]>()
    private static let csrfRegex = try! NSRegularExpression(pattern: #"csrftoken\s*=\s*"([A-Za-z0-9]+)""#)

    static func accountIdentity() throws -> String? {
        guard let stored = try CookieJarStore.loadSession(key: "hwCookies"),
              !stored.cookies.isEmpty else { return nil }
        return TokenStore.digest(stored.sessionId)
    }

    func saveLogin(cookies rawCookies: [StoredCookie]) async throws {
        var filtered = CookieJarStore.filter(rawCookies, allowedDomains: allDomains)
        guard filtered.contains(where: { CookieJarStore.host($0.domain, in: siteDomains) }) else {
            throw CarrierError.api("未检测到华为商城登录态，请确认登录后看到订单页再点完成")
        }
        // 真实查第一页订单确认登录成功（华为无固定单 Cookie 名）。
        let json = try await ask(
            "https://openapi.vmall.com/mcp/order/queryOrderListNoneCar",
            body: orderListBody(page: 1), cookies: &filtered, identity: nil, retry: false
        )
        guard json["orderList"] is [[String: Any]] else {
            let reason = CarrierJSON.str(json, "info", "description", "resultCode")
            throw CarrierError.api("华为商城尚未登录成功（\(reason.isEmpty ? "请看到订单列表后再点完成" : reason)）")
        }
        let anchor = filtered.first(where: { ["uid", "hwid", "userId"].contains($0.name) && !$0.value.isEmpty })?.value
            ?? UUID().uuidString
        try CookieJarStore.saveSession(StoredCookieSession(sessionId: "hw:" + anchor, cookies: filtered), key: key)
        SessionLedger.reset("hw")
        traceCache.clear()
    }

    func logout() throws {
        try TokenStore.clear(key: key)
        SessionLedger.reset("hw")
        traceCache.clear()
    }

    private func orderListBody(page: Int) -> [String: Any] {
        [
            "pageNo": page, "pageSize": 10, "live": 1, "queryHis": false,
            "optionalDataForEopRtn": ["shopBaseInfo"],
            "optionalDataList": ["skuCodeTopicDTO"],
            "sortType": "DESC", "fromRN": true, "portal": 2, "country": "CN", "lang": "zh_CN"
        ]
    }

    private func refreshCSRF(cookies: inout [StoredCookie]) async -> Bool {
        guard let url = URL(string: "https://openapi.vmall.com/csrftoken.js") else { return false }
        var req = URLRequest(url: url)
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.vmall.com", forHTTPHeaderField: "Origin")
        req.setValue("https://m.vmall.com/", forHTTPHeaderField: "Referer")
        req.setValue(CookieJarStore.cookieHeader(forHost: "openapi.vmall.com", cookies: cookies), forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              let text = String(data: data, encoding: .utf8) else { return false }
        cookies = CookieJarStore.merge(existing: cookies, from: http, url: url, allowedDomains: siteDomains)
        let ns = text as NSString
        guard let m = Self.csrfRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.range(at: 1).location != NSNotFound else { return false }
        let token = ns.substring(with: m.range(at: 1))
        cookies = cookies.filter { !($0.name == "CSRF-TOKEN" && CookieJarStore.host($0.domain, in: siteDomains)) }
        cookies.append(StoredCookie(name: "CSRF-TOKEN", value: token, domain: ".vmall.com", path: "/", isSecure: true, isHTTPOnly: false))
        return true
    }

    private func post(_ urlString: String, body: [String: Any], cookies: inout [StoredCookie], retry: Bool) async throws -> (json: [String: Any], status: Int) {
        guard let url = URL(string: urlString) else { throw CarrierError.badResponse("华为商城") }
        let csrf = cookies.first(where: { $0.name == "CSRF-TOKEN" && CookieJarStore.host($0.domain, in: siteDomains) })?.value
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(mobileSafariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.vmall.com", forHTTPHeaderField: "Origin")
        req.setValue("https://m.vmall.com/", forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        if let csrf, !csrf.isEmpty { req.setValue(csrf, forHTTPHeaderField: "CsrfToken") }
        req.setValue(CookieJarStore.cookieHeader(forHost: "openapi.vmall.com", cookies: cookies), forHTTPHeaderField: "Cookie")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: retry)
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("华为商城") }
        cookies = CookieJarStore.merge(existing: cookies, from: http, url: url, allowedDomains: siteDomains)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ([:], http.statusCode)
        }
        return (json, http.statusCode)
    }

    private func ask(_ urlString: String, body: [String: Any], cookies: inout [StoredCookie],
                     identity: String?, retry: Bool) async throws -> [String: Any] {
        if !cookies.contains(where: { $0.name == "CSRF-TOKEN" && CookieJarStore.host($0.domain, in: siteDomains) }) {
            _ = await refreshCSRF(cookies: &cookies)
        }
        var (json, status) = try await post(urlString, body: body, cookies: &cookies, retry: retry)
        if CarrierJSON.str(json, "resultCode") == "200917" {
            if await refreshCSRF(cookies: &cookies) {
                (json, status) = try await post(urlString, body: body, cookies: &cookies, retry: false)
            }
        }
        let code = CarrierJSON.str(json, "resultCode")
        if CarrierSessionStatus.hwExpired(httpStatus: status, code: code, authenticated: identity != nil) {
            if let identity, (try? Self.accountIdentity()) == identity {
                SessionLedger.record("hw", identity: identity, state: .expired)
            }
            throw CarrierError.sessionExpired("华为商城")
        }
        return json
    }

    func parcels() async throws -> [ParcelItem] {
        guard var stored = try CookieJarStore.loadSession(key: key), !stored.cookies.isEmpty else {
            throw CarrierError.notLoggedIn("华为商城")
        }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("hw", identity: identity).canSync else {
            throw CarrierError.sessionExpired("华为商城")
        }
        let before = stored.cookies
        var orders: [ParcelItem] = []
        var seen = Set<String>()
        for page in 1...3 {
            try Task.checkCancellation()
            if page > 1 { try await Task.sleep(nanoseconds: 500_000_000) }
            let json = try await ask("https://openapi.vmall.com/mcp/order/queryOrderListNoneCar",
                                     body: orderListBody(page: page), cookies: &stored.cookies,
                                     identity: identity, retry: true)
            guard let list = json["orderList"] as? [[String: Any]] else {
                if page == 1 {
                    let reason = CarrierJSON.str(json, "info", "description", "resultCode")
                    throw CarrierError.api("华为商城未返回订单列表：\(reason.isEmpty ? "请稍后再试" : reason)")
                }
                break
            }
            var added = 0
            for raw in list {
                if let parcel = StoreParcelParser.parseHWOrder(raw),
                   let oid = parcel.orderId, seen.insert(oid).inserted {
                    orders.append(parcel)
                    added += 1
                }
            }
            if list.isEmpty || added == 0 { break }
        }
        var enriched = 0
        for i in orders.indices {
            guard enriched < 6 else { break }
            guard !orders[i].isSigned, let oid = orders[i].orderId, oid.hasPrefix("hw:") else { continue }
            try Task.checkCancellation()
            if enriched > 0 { try await Task.sleep(nanoseconds: 400_000_000) }
            enriched += 1
            let code = String(oid.dropFirst(3))
            let detailBody: [String: Any] = [
                "orderCode": code, "live": 0,
                "optionalDataList": ["orderDetail", "orderContactList", "orderDelivery",
                                     "orderShipmentList", "orderLogisticsList", "orderLogList", "orderServiceLog"],
                "optionalDataForEopRtn": ["orderShipmentPackages", "unShipProductInfoList",
                                          "fromRN", "shippingTimeMsg", "storeFlashSendLogistics"],
                "portal": 2, "country": "CN", "lang": "zh_CN"
            ]
            guard let detail = try? await ask("https://openapi.vmall.com/mcp/v2/order/queryOrderDetail",
                                              body: detailBody, cookies: &stored.cookies,
                                              identity: identity, retry: false) else { continue }
            let info = StoreParcelParser.parseHWDetail(detail)
            if !info.mailNo.isEmpty { orders[i].mailNo = info.mailNo }
            if !info.company.isEmpty { orders[i].company = info.company }
            if let first = info.nodes.first {
                orders[i].latest = first.text
                if !first.time.isEmpty { orders[i].time = first.time }
                if PickupTextExtractor.isWaitingAtStation(first.text) && !orders[i].isSigned {
                    orders[i].status = "待取件"
                    orders[i].statusCode = "ARRIVED"
                    orders[i].pickupCode = PickupTextExtractor.pickupCode(in: first.text)
                    orders[i].station = PickupTextExtractor.station(in: first.text)
                }
            }
        }
        if stored.cookies != before, (try? Self.accountIdentity()) == identity {
            try? CookieJarStore.saveSession(stored, key: key)
        }
        return orders
    }

    func trace(orderId: String, force: Bool = false) async throws -> [TraceNode] {
        guard var stored = try CookieJarStore.loadSession(key: key), orderId.hasPrefix("hw:") else { return [] }
        let identity = TokenStore.digest(stored.sessionId)
        guard SessionLedger.state("hw", identity: identity).canSync else { throw CarrierError.sessionExpired("华为商城") }
        let code = String(orderId.dropFirst(3))
        let cacheKey = identity + ":" + code
        if !force, let cached = traceCache.value(for: cacheKey) { return cached }
        let detailBody: [String: Any] = [
            "orderCode": code, "live": 0,
            "optionalDataList": ["orderDetail", "orderContactList", "orderDelivery",
                                 "orderShipmentList", "orderLogisticsList", "orderLogList", "orderServiceLog"],
            "optionalDataForEopRtn": ["orderShipmentPackages", "unShipProductInfoList",
                                      "fromRN", "shippingTimeMsg", "storeFlashSendLogistics"],
            "portal": 2, "country": "CN", "lang": "zh_CN"
        ]
        let detail = try await ask("https://openapi.vmall.com/mcp/v2/order/queryOrderDetail",
                                   body: detailBody, cookies: &stored.cookies, identity: identity, retry: true)
        let nodes = StoreParcelParser.parseHWDetail(detail).nodes
        if !nodes.isEmpty { traceCache.insert(nodes, for: cacheKey) }
        return nodes
    }
}

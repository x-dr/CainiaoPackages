import Foundation
import WebKit
import CryptoKit

/// 淘宝 H5 MTOP 客户端：用 WebKit 登录态 Cookie 调菜鸟包裹接口。
/// 签名 sign = md5(token & t & appKey & data)，token 为 _m_h5_tk 下划线前段。
actor MtopClient {
    static let shared = MtopClient()
    private let appKey = "12574478"
    private var traceCache = ExpiringCache<(company: String, status: String, nodes: [TraceNode])>()
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 20
        return URLSession(configuration: cfg)
    }()

    // MARK: - Cookie（与登录 WebView 共用 WKWebsiteDataStore）

    func accountIdentity() async -> String? {
        let cookies = await taobaoCookies()
        guard let value = cookies.first(where: { $0.name == "unb" && !$0.value.isEmpty })?.value else { return nil }
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func logout() async {
        let store = await WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() {
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if ["taobao.com", "tmall.com", "cainiao.com", "guoguo-app.com"].contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) {
                await store.deleteCookie(cookie)
            }
        }
        SessionLedger.reset("cainiao")
        traceCache.clear()
    }

    private func taobaoCookies() async -> [HTTPCookie] {
        let store = await WKWebsiteDataStore.default().httpCookieStore
        let all = await store.allCookies()
        return all.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return (domain == "taobao.com" || domain.hasSuffix(".taobao.com")) &&
                (cookie.expiresDate.map { $0 > Date() } ?? true)
        }
    }

    private func absorb(_ response: HTTPURLResponse, url: URL) async {
        guard let fields = response.allHeaderFields as? [String: String] else { return }
        let store = await WKWebsiteDataStore.default().httpCookieStore
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
            await store.setCookie(cookie)
        }
    }

    // MARK: - 核心调用

    func mtop(_ api: String, data: [String: Any]) async throws -> [String: Any] {
        let payloadData = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
        guard let payload = String(data: payloadData, encoding: .utf8) else {
            throw MtopError.badResponse
        }
        var lastRet = ""
        var retriedTransport = false
        for _ in 0..<4 {
            try Task.checkCancellation()
            let cookies = await taobaoCookies()
            try Task.checkCancellation()
            guard let account = cookies.first(where: { $0.name == "unb" && !$0.value.isEmpty })?.value else {
                throw MtopError.noLogin
            }
            let identity = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
            guard SessionLedger.state("cainiao", identity: identity).canSync else { throw MtopError.sessionExpired }
            let token = cookies.first(where: { $0.name == "_m_h5_tk" })?
                .value.split(separator: "_").first.map(String.init) ?? ""
            let t = String(Int64(Date().timeIntervalSince1970 * 1000))
            let sign = Insecure.MD5.hash(data: Data("\(token)&\(t)&\(appKey)&\(payload)".utf8))
                .map { String(format: "%02x", $0) }.joined()
            var comps = URLComponents(string: "https://h5api.m.taobao.com/h5/\(api.lowercased())/1.0/")!
            comps.queryItems = [
                .init(name: "jsv", value: "2.7.4"),
                .init(name: "appKey", value: appKey),
                .init(name: "t", value: t),
                .init(name: "sign", value: sign),
                .init(name: "api", value: api),
                .init(name: "v", value: "1.0"),
                .init(name: "type", value: "originaljson"),
                .init(name: "dataType", value: "json"),
                .init(name: "data", value: payload),
            ]
            var req = URLRequest(url: comps.url!)
            req.setValue("https://h5.m.taobao.com/", forHTTPHeaderField: "Referer")
            req.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                         forHTTPHeaderField: "Cookie")
            let body: Data
            let resp: URLResponse
            do {
                (body, resp) = try await session.data(for: req)
            } catch {
                try RequestCancellation.rethrowIfCancelled(error)
                guard !retriedTransport, api == "mtop.cainiao.lpc.packageservice.queryPdsPackageDataList", ReadRequestPolicy.retryableError(error) else { throw error }
                retriedTransport = true
                try await ReadRequestPolicy.retryDelay()
                continue
            }
            try Task.checkCancellation()
            guard let http = resp as? HTTPURLResponse else { throw MtopError.badResponse }
            if !retriedTransport, api == "mtop.cainiao.lpc.packageservice.queryPdsPackageDataList", ReadRequestPolicy.retryableHTTP(http.statusCode) {
                retriedTransport = true
                try await ReadRequestPolicy.retryDelay()
                continue
            }
            // Do not write a response cookie into a different account session.
            let current = await taobaoCookies()
            try Task.checkCancellation()
            guard current.first(where: { $0.name == "unb" })?.value == cookies.first(where: { $0.name == "unb" })?.value else { throw MtopError.sessionExpired }
            await absorb(http, url: comps.url!)  // token 轮换写回 WebKit 存储
            try Task.checkCancellation()
            if http.statusCode == 401 {
                SessionLedger.record("cainiao", identity: identity, state: .expired)
                throw MtopError.sessionExpired
            }
            guard (200..<300).contains(http.statusCode) else {
                throw MtopError.api("HTTP \(http.statusCode)")
            }
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw MtopError.badResponse
            }
            let ret = (json["ret"] as? [String])?.first ?? ""
            lastRet = ret
            if ret.hasPrefix("SUCCESS") { return json }
            if ret.contains("SESSION_EXPIRED") || http.statusCode == 401 {
                SessionLedger.record("cainiao", identity: identity, state: .expired)
                throw MtopError.sessionExpired
            }
            let code = ret.components(separatedBy: "::").first ?? ret
            if ["FAIL_SYS_TOKEN_EXPIRED", "FAIL_SYS_TOKEN_EMPTY", "FAIL_SYS_TOKEN_ILLEGAL", "TOKEN_EXPIRED", "TOKEN_EMPTY", "TOKEN_ILLEGAL"].contains(code) { continue }
            throw MtopError.api(ret)
        }
        throw MtopError.api(lastRet)
    }

    // MARK: - 包裹列表

    func packages(pageSize: Int = 50, maxPages: Int = 20) async throws -> [ParcelItem] {
        guard pageSize > 0, maxPages > 0 else { throw MtopError.badResponse }
        var out: [ParcelItem] = []
        var seen = Set<String>()
        for page in 1...maxPages {
            let json = try await mtop(
                "mtop.cainiao.lpc.packageservice.queryPdsPackageDataList",
                data: ["pageSize": pageSize, "currentPage": page,
                       "needTemporality": false,
                       "needDynInfo": "{'needFindTemporality':true,'needAppointment':true}"])
            guard let outer = json["data"] as? [String: Any] else { throw MtopError.badResponse }
            let inner = outer["data"] as? [String: Any] ?? outer
            // 缺少 packages 或字段类型变化不等于空列表，避免覆盖有效缓存。
            guard let entries = inner["packages"] as? [[String: Any]] else {
                throw MtopError.badResponse
            }
            if !entries.isEmpty && entries.allSatisfy({
                str($0, "mailNo", "mail_no").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                throw MtopError.badResponse
            }
            let before = seen.count
            for pkg in entries {
                guard let parcel = ParcelParser.parse(pkg),
                      seen.insert(parcel.mailNo.uppercased()).inserted else { continue }
                out.append(parcel)
            }
            // 服务端 totalPage 恒为 1 不可信，翻到空页为止
            if entries.isEmpty { return out }
            // Repeated pages are not proof that the historical list is complete.
            guard seen.count > before else { throw MtopError.api("菜鸟分页重复，已保留原缓存") }
        }
        throw MtopError.api("菜鸟达到分页上限，已保留原缓存")
    }

    // MARK: - 身份码

    /// 菜鸟驿站出库身份码。H5 入口未验证，失败时抛错由 UI 展示。
    func identityCode() async throws -> String {
        let json = try await mtop("mtop.cainiao.nbpickup.identitycode.get", data: [:])
        if let code = findCode(json), !code.isEmpty { return code }
        throw MtopError.api("身份码接口未返回可用码")
    }

    private func findCode(_ value: Any, depth: Int = 0) -> String? {
        guard depth < 6 else { return nil }
        if let dict = value as? [String: Any] {
            for key in ["identityCode", "authCode", "code", "pickupCode", "qrCode", "content"] {
                if let v = dict[key] as? String, v.count >= 4, v.count <= 64,
                   !["success", "needSms"].contains(v.lowercased()) {
                    return v
                }
            }
            for v in dict.values {
                if let found = findCode(v, depth: depth + 1) { return found }
            }
        } else if let list = value as? [Any] {
            for v in list {
                if let found = findCode(v, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    // MARK: - 轨迹

    func trace(mailNo: String) async throws -> [TraceNode] {
        try await traceDetailed(mailNo: mailNo).nodes
    }

    func traceDetailed(mailNo: String, force: Bool = false) async throws
        -> (company: String, status: String, nodes: [TraceNode]) {
        guard let identity = await accountIdentity() else { throw MtopError.noLogin }
        let key = identity + ":" + mailNo.uppercased()
        if !force, let cached = traceCache.value(for: key) { return cached }
        let result = try await fetchTrace(mailNo: mailNo)
        try Task.checkCancellation()
        guard await accountIdentity() == identity else { throw MtopError.sessionExpired }
        if !result.nodes.isEmpty { traceCache.insert(result, for: key) }
        return result
    }

    private func fetchTrace(mailNo: String) async throws
        -> (company: String, status: String, nodes: [TraceNode]) {
        let primary = try await mtop(
            "mtop.cainiao.logisticsdetail.packages.pid.orderCode.mailNo.get",
            data: ["mailNo": mailNo])
        let nodes = extractNodes(primary)
        if !nodes.isEmpty {
            return (extractMeta(primary).company, extractMeta(primary).status, nodes)
        }

        var cpCode = ""
        do {
            let cp = try await mtop(
                "mtop.taobao.logisticsDetailTraceQueryService.queryCpByMailNo",
                data: ["mailNo": mailNo])
            if let result = (cp["data"] as? [String: Any])?["result"] as? [[String: Any]],
               let first = result.first {
                cpCode = str(first, "tpCode", "cpCode")
            }
        } catch {
            try RequestCancellation.rethrowIfCancelled(error)
        }
        try Task.checkCancellation()
        let alternate = try await mtop(
            "mtop.taobao.logisticstracedetailservice.queryalltrace",
            data: ["mailNo": mailNo, "cpCode": cpCode, "actor": "RECEIVER",
                   "isShowAllDetail": true, "isShowExceptionDetail": true,
                   "isShowExpressMan": true, "isShowConsignDetail": true,
                   "isShowDeliveryProgress": true, "isShowStationProxyOrder": true,
                   "isShowServiceProvider": true, "isStandard": true,
                   "isUnique": true, "ignoreInvalidNode": true])
        let meta = extractMeta(alternate)
        return (meta.company, meta.status, extractNodes(alternate))
    }

    private func extractMeta(_ json: [String: Any]) -> (company: String, status: String) {
        let data = json["data"] as? [String: Any] ?? [:]
        let payload = data["data"] as? [String: Any] ?? data
        var containers: [[String: Any]] = [payload, data]
        if let result = payload["result"] as? [[String: Any]], let first = result.first {
            containers.insert(first, at: 0)
        }
        if let result = payload["result"] as? [String: Any] {
            containers.insert(result, at: 0)
        }
        var company = ""
        var status = ""
        for c in containers {
            if company.isEmpty {
                company = str(c, "partnerName", "cpName", "companyName", "logisticsCompanyName")
            }
            if status.isEmpty {
                let code = str(c, "logisticsStatus", "packageStatus", "status")
                status = code.uppercased() == "SIGN" ? "已签收"
                    : str(c, "logisticsStatusDesc", "statusDesc")
                if status.isEmpty && !code.isEmpty && code.count <= 12 { status = code }
            }
        }
        return (company, status)
    }

    private func extractNodes(_ json: [String: Any]) -> [TraceNode] {
        let data = json["data"] as? [String: Any] ?? [:]
        let payload = data["data"] as? [String: Any] ?? data
        var containers: [[String: Any]] = [payload, data]
        if let result = payload["result"] as? [[String: Any]], let first = result.first {
            containers.insert(first, at: 0)
        }
        for c in containers {
            for key in ["detailList", "traceList", "transitList", "traces", "routeList"] {
                guard let list = c[key] as? [[String: Any]], !list.isEmpty else { continue }
                let nodes = list.compactMap { item -> TraceNode? in
                    let text = str(item, "standerdDesc", "standardDesc", "statusDesc", "desc", "content")
                    guard !text.isEmpty else { return nil }
                    return TraceNode(time: str(item, "time", "ocurrTimeStr", "occurTimeStr", "gmtCreate"),
                                     text: text)
                }
                // 倒序：最新物流在最上面。时间字符串可直接比较时按时间降序，
                // 否则按接口顺序反转。
                if nodes.allSatisfy({ $0.time.count >= 10 }) {
                    return nodes.sorted { $0.time > $1.time }
                }
                return nodes.reversed()
            }
        }
        return []
    }

    private func str(_ dict: [String: Any], _ keys: String...) -> String {
        for k in keys {
            if let v = dict[k] as? String, !v.isEmpty { return v }
            if let v = dict[k] as? NSNumber { return v.stringValue }
        }
        return ""
    }

}

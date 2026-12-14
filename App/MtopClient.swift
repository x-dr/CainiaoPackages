import Foundation
import WebKit
import CryptoKit

/// 淘宝 H5 MTOP 客户端：用 WebKit 登录态 Cookie 调菜鸟包裹接口。
/// 签名 sign = md5(token & t & appKey & data)，token 为 _m_h5_tk 下划线前段。
actor MtopClient {
    static let shared = MtopClient()
    private let appKey = "12574478"
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 20
        return URLSession(configuration: cfg)
    }()

    // MARK: - Cookie（与登录 WebView 共用 WKWebsiteDataStore）

    private func taobaoCookies() async -> [HTTPCookie] {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let all = await store.allCookies()
        return all.filter { $0.domain.contains("taobao.com") }
    }

    private func absorb(_ response: HTTPURLResponse, url: URL) async {
        guard let fields = response.allHeaderFields as? [String: String] else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
            await store.setCookie(cookie)
        }
    }

    // MARK: - 核心调用

    func mtop(_ api: String, data: [String: Any], version: String = "1.0",
              host: String = "h5api.m.taobao.com", pathSuffix: String = "") async throws -> [String: Any] {
        let payloadData = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
        guard let payload = String(data: payloadData, encoding: .utf8) else {
            throw MtopError.badResponse
        }
        var lastRet = ""
        for _ in 0..<3 {
            try Task.checkCancellation()
            let cookies = await taobaoCookies()
            try Task.checkCancellation()
            guard cookies.contains(where: { $0.name == "unb" && !$0.value.isEmpty }) else {
                throw MtopError.noLogin
            }
            let token = cookies.first(where: { $0.name == "_m_h5_tk" })?
                .value.split(separator: "_").first.map(String.init) ?? ""
            let t = String(Int64(Date().timeIntervalSince1970 * 1000))
            let sign = Insecure.MD5.hash(data: Data("\(token)&\(t)&\(appKey)&\(payload)".utf8))
                .map { String(format: "%02x", $0) }.joined()
            var comps = URLComponents(string: "https://\(host)/h5/\(api.lowercased())/\(version)/\(pathSuffix)")!
            comps.queryItems = [
                .init(name: "jsv", value: "2.7.4"),
                .init(name: "appKey", value: appKey),
                .init(name: "t", value: t),
                .init(name: "sign", value: sign),
                .init(name: "api", value: api),
                .init(name: "v", value: version),
                .init(name: "type", value: "originaljson"),
                .init(name: "dataType", value: "json"),
                .init(name: "data", value: payload),
            ]
            var req = URLRequest(url: comps.url!)
            req.setValue("https://h5.m.taobao.com/", forHTTPHeaderField: "Referer")
            req.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                         forHTTPHeaderField: "Cookie")
            let (body, resp) = try await session.data(for: req)
            try Task.checkCancellation()
            guard let http = resp as? HTTPURLResponse else { throw MtopError.badResponse }
            await absorb(http, url: comps.url!)  // token 轮换写回 WebKit 存储
            try Task.checkCancellation()
            guard (200..<300).contains(http.statusCode) else {
                throw MtopError.api("HTTP \(http.statusCode)")
            }
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw MtopError.badResponse
            }
            let ret = (json["ret"] as? [String])?.first ?? ""
            lastRet = ret
            if ret.hasPrefix("SUCCESS") { return json }
            if ret.contains("SESSION_EXPIRED") { throw MtopError.sessionExpired }
            if ret.contains("TOKEN") { continue }  // 新 token 已下发，重签重试
            throw MtopError.api(ret)
        }
        throw MtopError.api(lastRet)
    }

    // MARK: - 包裹列表

    func packages(pageSize: Int = 50, maxPages: Int = 10) async throws -> [ParcelItem] {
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
            for pkg in entries {
                guard let parcel = ParcelParser.parse(pkg),
                      seen.insert(parcel.mailNo.uppercased()).inserted else { continue }
                out.append(parcel)
            }
            // 服务端 totalPage 恒为 1 不可信，翻到空页为止
            if entries.isEmpty { break }
        }
        return out
    }


    // MARK: - 驿站取件码（补 needSms）

    /// 凭淘宝登录态取 pickUpToken，再查驿站待取件列表。
    /// token 接口来自菜鸟 App（getPickUpToken.cn，无必填参数、需 session）；
    /// getPickUpInfo 来自小程序抓包（凭 token 返回真实取件码）。
    /// H5 cookie 能否拿到 token 未实证，失败由调用方隔离展示。
    func stationPickupCodes() async throws -> [String: (code: String, station: String)] {
        var token = ""
        var lastError: Error?
        for version in ["2.0", "1.0"] {
            do {
                let json = try await mtop(
                    "mtop.cainiao.guoguouser.pickup.single.getPickUpToken.cn",
                    data: [:], version: version)
                if let t = findString(json, keys: ["pickUpToken", "pickupToken", "token"]),
                   t.count >= 8 { token = t; break }
                lastError = MtopError.api("getPickUpToken 未返回 token")
            } catch { lastError = error }
        }
        guard !token.isEmpty else { throw lastError ?? MtopError.badResponse }

        // 先走 h5api 同签名通道，失败再试小程序网关 acs（同 appKey/签名，无 c 参数）。
        var info: [String: Any]?
        do {
            info = try await mtop("mtop.cainiao.guoguouser.pickup.single.getPickUpInfo",
                                  data: ["pickUpToken": token])
        } catch {
            info = try await mtop("mtop.cainiao.guoguouser.pickup.single.getPickUpInfo",
                                  data: ["pickUpToken": token],
                                  host: "acs.m.guoguo-app.com", pathSuffix: "2.0/")
        }
        guard let info else { throw MtopError.badResponse }
        return Self.parsePickupInfo(info)
    }

    /// 解析 getPickUpInfo 响应：data.packAgeInfo 为 JSON 字符串（也兼容数组）。
    static func parsePickupInfo(_ json: [String: Any]) -> [String: (code: String, station: String)] {
        let data = json["data"] as? [String: Any] ?? [:]
        var groups: [[String: Any]] = []
        if let raw = data["packAgeInfo"] as? String,
           let parsed = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
           let list = parsed as? [[String: Any]] {
            groups = list
        } else if let list = data["packAgeInfo"] as? [[String: Any]] {
            groups = list
        }
        var out: [String: (code: String, station: String)] = [:]
        for group in groups {
            let station = (group["stationName"] as? String) ?? ""
            for item in group["packageList"] as? [[String: Any]] ?? [] {
                let mailNo = ((item["mailNo"] as? String) ?? "").uppercased()
                let code = (item["authCode"] as? String) ?? ""
                guard !mailNo.isEmpty, !code.isEmpty,
                      code.lowercased() != "needsms" else { continue }
                out[mailNo] = (code, station)
            }
        }
        return out
    }

    private func findString(_ value: Any, keys: [String], depth: Int = 0) -> String? {
        guard depth < 6 else { return nil }
        if let dict = value as? [String: Any] {
            for key in keys {
                if let v = dict[key] as? String, !v.isEmpty { return v }
            }
            for v in dict.values {
                if let found = findString(v, keys: keys, depth: depth + 1) { return found }
            }
        } else if let list = value as? [Any] {
            for v in list {
                if let found = findString(v, keys: keys, depth: depth + 1) { return found }
            }
        }
        return nil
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

    func traceDetailed(mailNo: String) async throws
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

import Foundation
import CryptoKit
import Security

/// 中通 / 圆通官网通道客户端（逆向结论见仓库外 zto_re / yto_re 报告）。
/// 两家官网接口均明文、无请求签名，鉴权只靠 token 头；token 存 Keychain。
/// 真实登录与列表字段未经真机验证，解析全部做容错，服务端错误原样抛出便于截图定位。

enum CarrierError: LocalizedError {
    case notLoggedIn(String)
    case sessionExpired(String)
    case api(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn(let name): return "\(name)还没登录，请在「账号」里登录"
        case .sessionExpired(let name): return "\(name)登录已过期，请重新登录"
        case .api(let msg): return msg
        case .badResponse(let name): return "\(name)接口返回数据无法解析"
        }
    }
}

// MARK: - Keychain

enum TokenStore {
    private static let lock = NSLock()
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
    }
    static func save(_ value: String, key: String) throws {
        guard !value.isEmpty else { throw CarrierError.api("登录凭据为空") }
        lock.lock(); defer { lock.unlock() }
        let q = query(key)
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        var result = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            var add = q
            add[kSecValueData as String] = Data(value.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            result = SecItemAdd(add as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw CarrierError.api("无法保存登录凭据（Keychain \(result)）") }
    }
    static func read(key: String) throws -> String {
        lock.lock(); defer { lock.unlock() }
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &item)
        if result == errSecItemNotFound { return "" }
        guard result == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8)
        else { throw CarrierError.api("无法读取登录凭据（Keychain \(result)）") }
        return value
    }
    static func load(key: String) -> String { (try? read(key: key)) ?? "" }
    static func clear(key: String) throws {
        lock.lock(); defer { lock.unlock() }
        let result = SecItemDelete(query(key) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw CarrierError.api("无法清除登录凭据（Keychain \(result)）")
        }
    }
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - JSON 容错工具


private func carrierSession() -> URLSession {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.httpCookieStorage = nil
    cfg.timeoutIntervalForRequest = 20
    return URLSession(configuration: cfg)
}

/// 圆通官网 axios 开了 withCredentials：图形码接口会下发 WAF 会话 cookie（acw_tc），
/// 发码/登录必须带同一套 cookie，否则图形码校验必失败。专用带 cookie 的 session，
/// 取图、发码、登录、列表全程共用。
private func ytoCookieSession() -> URLSession {
    let cfg = URLSessionConfiguration.default
    cfg.httpCookieStorage = HTTPCookieStorage.shared
    cfg.httpCookieAcceptPolicy = .always
    cfg.httpShouldSetCookies = true
    cfg.timeoutIntervalForRequest = 20
    return URLSession(configuration: cfg)
}

private func readTransport(_ request: URLRequest, session: URLSession, retry: Bool) async throws -> (Data, URLResponse) {
    var retried = false
    while true {
        try Task.checkCancellation()
        do {
            let result = try await session.data(for: request)
            try Task.checkCancellation()
            if retry && !retried, let response = result.1 as? HTTPURLResponse,
               ReadRequestPolicy.retryableHTTP(response.statusCode) {
                retried = true
                try await ReadRequestPolicy.retryDelay()
                continue
            }
            return result
        } catch {
            try RequestCancellation.rethrowIfCancelled(error)
            guard retry, !retried, ReadRequestPolicy.retryableError(error) else { throw error }
            retried = true
            try await ReadRequestPolicy.retryDelay()
        }
    }
}

private let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

// MARK: - 中通

/// 官网网关 hdgateway.zto.com，明文 JSON POST，x-token 头鉴权，无签名。
/// 登录：密码登录免滑块（首选）；短信发码需顶象滑块，改走官网 WebView 登录后取 cookie。
actor ZTOClient {
    static let shared = ZTOClient()
    private let session = carrierSession()
    private let base = "https://hdgateway.zto.com"
    private var detailCache = ExpiringCache<(pickupCode: String, station: String, stationAddress: String, nodes: [TraceNode])>()
    private var traceCache = ExpiringCache<[TraceNode]>()

    static var token: String { TokenStore.load(key: "ztoToken") }
    static var isLoggedIn: Bool { !token.isEmpty }
    static var phone: String {
        get { UserDefaults.standard.string(forKey: "ztoPhone") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "ztoPhone") }
    }

    static func saveToken(_ token: String, phone: String) throws {
        try TokenStore.save(token, key: "ztoToken")
        Self.phone = phone
        SessionLedger.reset("zto")
    }

    static func logout() throws {
        try TokenStore.clear(key: "ztoToken")
        phone = ""
        SessionLedger.reset("zto")
    }

    private func post(_ path: String, body: [String: Any],
                      withToken: Bool = true) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw CarrierError.badResponse("中通") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.zto.com/", forHTTPHeaderField: "Referer")
        if withToken {
            let token = try TokenStore.read(key: "ztoToken")
            guard !token.isEmpty else { throw CarrierError.notLoggedIn("中通") }
            guard SessionLedger.state("zto", identity: TokenStore.digest(token)).canSync else { throw CarrierError.sessionExpired("中通") }
            req.setValue(token, forHTTPHeaderField: "x-token")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: ["/Order_GetReceiveList", "/Order_GetList", "/ec/order/queryRecieveOrderListByDc", "/ec/order/orderList"].contains(path))
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("中通") }
        if withToken, req.value(forHTTPHeaderField: "x-token") != Self.token {
            throw CarrierError.api("中通账号已变更，请重新同步")
        }
        if CarrierSessionStatus.ztoExpired(httpStatus: http.statusCode, code: "", authenticated: withToken) {
            if let token = req.value(forHTTPHeaderField: "x-token"), token == Self.token {
                SessionLedger.record("zto", identity: TokenStore.digest(token), state: .expired)
            }
            throw CarrierError.sessionExpired("中通")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CarrierError.api("中通\(path) HTTP \(http.statusCode)："
                + (String(data: data.prefix(200), encoding: .utf8) ?? ""))
        }
        if CarrierSessionStatus.ztoExpired(httpStatus: http.statusCode, code: CarrierJSON.str(json, "statusCode", "code"), authenticated: withToken) {
            if let token = req.value(forHTTPHeaderField: "x-token"), token == Self.token {
                SessionLedger.record("zto", identity: TokenStore.digest(token), state: .expired)
            }
            throw CarrierError.sessionExpired("中通")
        }
        let status = json["status"] as? Bool ?? true
        if !status || http.statusCode != 200 {
            let code = CarrierJSON.str(json, "statusCode", "code")
            let message = CarrierJSON.str(json, "message", "msg")
            throw CarrierError.api("中通\(path) 返回 \(code) \(message)（HTTP \(http.statusCode)）")
        }
        return json
    }

    func loginByPassword(phone: String, password: String) async throws {
        let json = try await post("/auth_account_loginByPassword",
                                  body: ["userName": phone, "password": password,
                                         "isAgainBind": false],
                                  withToken: false)
        let token = CarrierJSON.findString(json, keys: ["token"])
        guard !token.isEmpty else {
            throw CarrierError.api("中通密码登录未返回 token：\(CarrierJSON.str(json, "message"))")
        }
        try Self.saveToken(token, phone: phone)
    }

    func loginBySMS(phone: String, code: String) async throws {
        let json = try await post("/auth_account_loginOrRegisterBySmsVerifyCode",
                                  body: ["mobile": phone, "verifyCode": code,
                                         "isAgainBind": false],
                                  withToken: false)
        let token = CarrierJSON.findString(json, keys: ["token"])
        guard !token.isEmpty else {
            throw CarrierError.api("中通短信登录未返回 token：\(CarrierJSON.str(json, "message"))")
        }
        try Self.saveToken(token, phone: phone)
    }

    /// 收件 + 寄件：服务端限制单窗口时间跨度 ≤90 天（E0100），
    /// 按 60 天一段 × 3 段连续窗口拉取（覆盖近 180 天），段内分页，段间按运单号去重。
    func parcels(days: Int = 180) async throws -> (receive: [ParcelItem], sent: [ParcelItem]) {
        let days = max(1, min(180, days))
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let now = Date()
        let day: TimeInterval = 24 * 3600
        // [近60天, 60~120天, 120~180天]，边界首尾相接不重不漏（重复件靠去重兜底）
        let windows: [(start: Date, end: Date)] = (0..<((days + 59) / 60)).map { i in
            (start: now.addingTimeInterval(-Double(min(days, (i + 1) * 60)) * day),
             end: now.addingTimeInterval(-Double(i * 60) * day))
        }

        func fetch(path: String, extra: [String: Any], sent: Bool) async throws -> [ParcelItem] {
            var seen = Set<String>()
            var all: [ParcelItem] = []
            for window in windows {
                var windowRawCount = 0
                var windowSeen = Set<String>()
                for page in 1...20 {
                    var body = extra
                    body["startTime"] = fmt.string(from: window.start)
                    body["endTime"] = fmt.string(from: window.end)
                    body["keyword"] = ""
                    body["pageIndex"] = page
                    body["pageSize"] = 50
                    let json = try await post(path, body: body)
                    guard let response = CarrierJSON.page(from: json) else {
                        throw CarrierError.badResponse("中通列表")
                    }
                    let items = response.items
                    windowRawCount += items.count
                    let before = windowSeen.count
                    for item in items {
                        guard let parcel = Self.parse(item, sent: sent) else {
                            throw CarrierError.badResponse("中通包裹")
                        }
                        let key = parcel.mailNo.uppercased()
                        windowSeen.insert(key)
                        if seen.insert(key).inserted { all.append(parcel) }
                    }
                    let hasMore = ReadPagination.hasMore(page: page, rawCount: items.count, pageSize: 50,
                        accumulated: windowRawCount, totalPages: response.totalPages, totalCount: response.totalCount)
                    if page > 1 && !items.isEmpty && windowSeen.count == before {
                        throw CarrierError.api("中通分页重复，已保留原缓存")
                    }
                    if !hasMore { break }
                    if items.isEmpty || page == 20 {
                        throw CarrierError.api("中通列表分页不完整，请稍后重试")
                    }
                }
            }
            return all
        }

        // 收件列表参数与中通官网 WAP 抓包一致（2026-12-14）：
        // statusList:[] + contactLabelValues:[] + loadMore:false，
        // 不带 billStatus / needContactsInternal。抓包响应含亲情号件
        // （contactTag 非空、isReceiver=false），证明这套参数下发亲友件。
        // 官网 WAP 响应已观察到亲友件；App 登录后的实际同步仍需真机验证。
        // 旧版用的投诉页参数（billStatus 子集 + needContactsInternal:false）
        // 会漏亲友件，已弃用；needContactsInternal:true 兜底请求也一并去掉，
        // 避免每段多拉一遍无谓请求。
        let receive = try await fetch(
            path: "/Order_GetReceiveList",
            extra: ["statusList": [String](),
                    "contactLabelValues": [String](),
                    "loadMore": false],
            sent: false)
        // 寄件列表无抓包证据，不套用收件参数，保持原样。
        let sent = try await fetch(path: "/Order_GetList", extra: [:], sent: true)
        return (receive, sent)
    }

    /// 详情：取件码/驿站 + 轨迹。
    func detail(mailNo: String, force: Bool = false) async throws
        -> (pickupCode: String, station: String, stationAddress: String, nodes: [TraceNode]) {
        let token = try TokenStore.read(key: "ztoToken")
        guard !token.isEmpty else { throw CarrierError.notLoggedIn("中通") }
        let key = TokenStore.digest(token) + ":" + mailNo.uppercased()
        if !force, let value = detailCache.value(for: key) { return value }
        let json = try await post("/getOrderBillDetailForPC", body: ["billCode": mailNo])
        let result = CarrierJSON.dict(json["result"])
        let info = CarrierJSON.dict(result["orderDetailInfo"])
        let pick = CarrierJSON.dict(info["pickAgent"])
        var nodes = Self.nodes(from: CarrierJSON.list(info["traces"]))
        if nodes.isEmpty {
            nodes = Self.nodes(from: CarrierJSON.list(result["traces"]))
        }
        guard Self.token == token else { throw CarrierError.sessionExpired("中通") }
        let value = (pickupCode: CarrierJSON.cleanPickupCode(CarrierJSON.str(pick, "pickCode")),
                     station: CarrierJSON.str(pick, "agentName"),
                     stationAddress: CarrierJSON.str(pick, "agentAddress"),
                     nodes: nodes)
        if !value.nodes.isEmpty || !value.pickupCode.isEmpty { detailCache.insert(value, for: key) }
        return value
    }

    func trace(mailNo: String, force: Bool = false) async throws -> [TraceNode] {
        let key = TokenStore.digest(Self.token) + ":" + mailNo.uppercased()
        if !force, let value = traceCache.value(for: key) { return value }
        let value = try await fetchTrace(mailNo: mailNo)
        if !value.isEmpty { traceCache.insert(value, for: key) }
        return value
    }

    private func fetchTrace(mailNo: String) async throws -> [TraceNode] {
        let json = try await post("/batchGetTrace",
                                  body: ["items": [["billCode": mailNo]]],
                                  withToken: false)
        let items = CarrierJSON.items(from: json)
        if let first = items.first {
            let nodes = Self.nodes(from: CarrierJSON.list(first["traces"]))
            if !nodes.isEmpty { return nodes }
        }
        return Self.nodes(from: CarrierJSON.list(CarrierJSON.dict(json["result"])["traces"]))
    }

    private static func nodes(from traces: [[String: Any]]) -> [TraceNode] {
        ZTOParcelParser.nodes(from: traces)
    }

    private static func parse(_ item: [String: Any], sent: Bool) -> ParcelItem? {
        ZTOParcelParser.parse(item, sent: sent)
    }
}


// MARK: - 圆通

/// 官网同源 /ec/ 接口，jwt-token 头鉴权，无签名。
/// 登录：图形码（4 位）→ 发短信 → 短信登录，纯原生可完成。
actor YTOClient {
    static let shared = YTOClient()
    // 必须带 cookie：图形码/发码/登录共用同一会话（官网 withCredentials）
    private let session = ytoCookieSession()
    private let base = "https://www.yto.net.cn"
    private var warmedUp = false
    private var traceCache = ExpiringCache<[TraceNode]>()

    static var token: String { TokenStore.load(key: "ytoToken") }
    static var isLoggedIn: Bool { !token.isEmpty }
    static var phone: String {
        get { UserDefaults.standard.string(forKey: "ytoPhone") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "ytoPhone") }
    }

    static func logout() throws {
        try TokenStore.clear(key: "ytoToken")
        phone = ""
        SessionLedger.reset("yto")
        for cookie in HTTPCookieStorage.shared.cookies ?? [] {
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if domain == "yto.net.cn" || domain.hasSuffix(".yto.net.cn") { HTTPCookieStorage.shared.deleteCookie(cookie) }
        }
    }

    private func request(_ path: String, method: String = "POST",
                         query: [URLQueryItem] = [],
                         body: Any? = nil,
                         withToken: Bool = true) async throws -> (json: Any, headers: [AnyHashable: Any]) {
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.httpShouldHandleCookies = true
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("PC", forHTTPHeaderField: "source")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("https://www.yto.net.cn/", forHTTPHeaderField: "Referer")
        if withToken {
            let token = try TokenStore.read(key: "ytoToken")
            guard !token.isEmpty else { throw CarrierError.notLoggedIn("圆通") }
            let identity = TokenStore.digest(Self.phone.isEmpty ? token : Self.phone)
            guard SessionLedger.state("yto", identity: identity).canSync else { throw CarrierError.sessionExpired("圆通") }
            req.setValue(token, forHTTPHeaderField: "jwt-token")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        try Task.checkCancellation()
        let (data, resp) = try await readTransport(req, session: session, retry: ["/Order_GetReceiveList", "/Order_GetList", "/ec/order/queryRecieveOrderListByDc", "/ec/order/orderList"].contains(path))
        try Task.checkCancellation()
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("圆通") }
        if CarrierSessionStatus.ytoExpired(httpStatus: http.statusCode, code: "", authenticated: withToken) {
                if let token = req.value(forHTTPHeaderField: "jwt-token"), token == Self.token {
                    SessionLedger.record("yto", identity: TokenStore.digest(Self.phone.isEmpty ? token : Self.phone), state: .expired)
                }
                throw CarrierError.sessionExpired("圆通")
            }
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            throw CarrierError.badResponse("圆通")
        }
        if http.statusCode != 200 {
            let dict = json as? [String: Any] ?? [:]
            let code = CarrierJSON.str(dict, "code", "statusCode")
            var message = CarrierJSON.str(dict, "message", "msg")
            if message.isEmpty {
                message = String(data: data.prefix(160), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            if CarrierSessionStatus.ytoExpired(httpStatus: http.statusCode, code: code, authenticated: withToken) {
                if let token = req.value(forHTTPHeaderField: "jwt-token"), token == Self.token {
                    SessionLedger.record("yto", identity: TokenStore.digest(Self.phone.isEmpty ? token : Self.phone), state: .expired)
                }
                throw CarrierError.sessionExpired("圆通")
            }
            throw CarrierError.api("圆通\(path) 返回 \(code) \(message)（HTTP \(http.statusCode)）")
        }
        if let dict = json as? [String: Any] {
            let code = CarrierJSON.str(dict, "code")
            let okCodes = ["", "0", "200", "success", "SUCCESS"]
            if !okCodes.contains(code) {
                let message = CarrierJSON.str(dict, "message", "msg")
                if CarrierSessionStatus.ytoExpired(httpStatus: http.statusCode, code: code, authenticated: withToken) {
                if let token = req.value(forHTTPHeaderField: "jwt-token"), token == Self.token {
                    SessionLedger.record("yto", identity: TokenStore.digest(Self.phone.isEmpty ? token : Self.phone), state: .expired)
                }
                throw CarrierError.sessionExpired("圆通")
            }
                throw CarrierError.api("圆通\(path) 返回 \(code) \(message)")
            }
        }
        // Only a successful response to the still-current authenticated session may rotate its token.
        if withToken {
            guard req.value(forHTTPHeaderField: "jwt-token") == Self.token else {
                throw CarrierError.api("圆通账号已变更，请重新同步")
            }
            if let newToken = http.value(forHTTPHeaderField: "jwt-token"), !newToken.isEmpty {
                try TokenStore.save(newToken, key: "ytoToken")
            }
        }
        return (json, http.allHeaderFields)
    }

    /// 图形验证码：返回图片数据与 randValue。
    /// 首次先访问官网首页拿 WAF 会话 cookie，再取图，保证与发码同一会话。
    func captcha() async throws -> (image: Data, randValue: String) {
        if !warmedUp {
            warmedUp = true
            if let url = URL(string: base + "/") {
                var req = URLRequest(url: url)
                req.httpShouldHandleCookies = true
                req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
                _ = try? await session.data(for: req)
            }
        }
        let (json, _) = try await request("/ec/user/vcode", method: "GET", withToken: false)
        let base64 = CarrierJSON.findString(json, keys: ["base64Img", "img", "image", "captcha"])
        let rand = CarrierJSON.findString(json, keys: ["randValue", "rand", "key"])
        let cleaned = base64.components(separatedBy: ",").last ?? base64
        guard let data = Data(base64Encoded: cleaned), !rand.isEmpty else {
            throw CarrierError.api("圆通图形码接口未返回图片（字段可能已变）")
        }
        return (data, rand)
    }

    func sendSMS(phone: String, captchaCode: String, randValue: String) async throws {
        _ = try await request("/ec/loginsendsms", query: [
            .init(name: "randValue", value: randValue),
            .init(name: "code", value: captchaCode),
            .init(name: "username", value: phone),
        ], withToken: false)
    }

    func loginBySMS(phone: String, code: String) async throws {
        let (json, headers) = try await request("/ec/user/login", query: [
            .init(name: "username", value: phone),
            .init(name: "smsCode", value: code),
        ], withToken: false)
        var token = CarrierJSON.findString(json, keys: ["token", "jwtToken", "jwt-token"])
        if token.isEmpty {
            for (key, value) in headers where "\(key)".lowercased() == "jwt-token" {
                token = "\(value)"
            }
        }
        guard !token.isEmpty else {
            let dict = json as? [String: Any] ?? [:]
            throw CarrierError.api("圆通短信登录未返回 token：\(CarrierJSON.str(dict, "message", "msg"))")
        }
        try TokenStore.save(token, key: "ytoToken")
        Self.phone = phone
        SessionLedger.reset("yto")
    }

    func parcels() async throws -> (receive: [ParcelItem], sent: [ParcelItem]) {
        let phone = Self.phone
        func fetch(_ path: String, sent: Bool) async throws -> [ParcelItem] {
            var output: [ParcelItem] = []
            var seen = Set<String>()
            var rawCount = 0
            for page in 1...20 {
                try Task.checkCancellation()
                var body: [String: Any] = ["pageNo": page, "limit": 50]
                if sent { body["flag"] = 0 } else { body["receiverPhone"] = phone }
                let (json, _) = try await request(path, body: body)
                guard let dict = json as? [String: Any], let response = CarrierJSON.page(from: dict) else {
                    throw CarrierError.badResponse("圆通列表")
                }
                rawCount += response.items.count
                let before = seen.count
                for item in response.items {
                    guard let parcel = Self.parse(item, sent: sent) else { throw CarrierError.badResponse("圆通包裹") }
                    if seen.insert(parcel.mailNo.uppercased()).inserted { output.append(parcel) }
                }
                let more = ReadPagination.hasMore(page: page, rawCount: response.items.count, pageSize: 50,
                    accumulated: rawCount, totalPages: response.totalPages, totalCount: response.totalCount)
                if !more { return output }
                if response.items.isEmpty || seen.count == before || page == 20 {
                    throw CarrierError.api("圆通分页不完整，已保留原缓存")
                }
            }
            throw CarrierError.api("圆通分页不完整")
        }
        let receive = try await fetch("/ec/order/queryRecieveOrderListByDc", sent: false)
        let sent = try await fetch("/ec/order/orderList", sent: true)
        return (receive, sent)
    }

    func trace(mailNo: String, force: Bool = false) async throws -> [TraceNode] {
        let key = TokenStore.digest(Self.token) + ":" + mailNo.uppercased()
        if !force, let value = traceCache.value(for: key) { return value }
        let value = try await fetchTrace(mailNo: mailNo)
        if !value.isEmpty { traceCache.insert(value, for: key) }
        return value
    }

    private func fetchTrace(mailNo: String) async throws -> [TraceNode] {
        let (json, _) = try await request("/ec/order/gwWaybillInfoList",
                                          body: [mailNo], withToken: false)
        var containers: [[String: Any]] = []
        if let list = json as? [[String: Any]] { containers = list }
        if let dict = json as? [String: Any] {
            containers = CarrierJSON.items(from: dict)
            if containers.isEmpty { containers = [dict] }
        }
        for container in containers {
            let nodes = CarrierJSON.list(container["waybillProcessInfo"]).compactMap { t -> TraceNode? in
                let text = CarrierJSON.str(t, "description", "desc", "content")
                guard !text.isEmpty else { return nil }
                return TraceNode(time: CarrierJSON.str(t, "opTime", "time"), text: text)
            }
            if !nodes.isEmpty {
                if nodes.allSatisfy({ $0.time.count >= 10 }) {
                    return nodes.sorted { $0.time > $1.time }
                }
                return nodes.reversed()
            }
        }
        return []
    }

    private static func parse(_ item: [String: Any], sent: Bool) -> ParcelItem? {
        let mailNo = CarrierJSON.str(item, "mailNo", "waybillNo", "billCode")
        guard !mailNo.isEmpty else { return nil }
        let track = CarrierJSON.dict(item["trackInfoDto"])
        let opCode = CarrierJSON.str(track, "opCode")
        var status = CarrierJSON.str(item, "orderStatusName", "statusName", "status")
        var statusCode = ""
        switch opCode {
        case "751":
            status = "待取件"; statusCode = "ARRIVED"
        case "745", "311", "310":
            status = "已签收"; statusCode = "SIGN"
        case "710", "741", "746":
            if status.isEmpty { status = "派送中" }
            statusCode = "DELIVERING"
        default:
            if status.contains("签收") { statusCode = "SIGN" }
        }
        if status.isEmpty { status = "运输中" }
        let senderCity = CarrierJSON.str(item, "senderCityName", "senderCity")
        let receiverCity = CarrierJSON.str(item, "receiverCityName", "receiverCity")
        var parcel = ParcelItem(
            mailNo: mailNo,
            company: "圆通速递",
            status: status,
            title: CarrierJSON.str(item, "goodsName", "itemName", "title"),
            station: CarrierJSON.str(item, "stationName"),
            pickupCode: "",
            statusCode: statusCode,
            receiver: CarrierJSON.str(item, "receiverName"),
            latest: CarrierJSON.str(track, "description", "desc"),
            time: CarrierJSON.str(track, "opTime", "time"),
            route: [senderCity, receiverCity].filter { !$0.isEmpty }.joined(separator: " → "),
            consignDate: CarrierJSON.str(item, "orderCreateTime", "canvassTime", "createTime")
        )
        parcel.sourceDesc = "圆通"
        parcel.carrierSource = "圆通"
        parcel.isSentParcel = sent
        if sent {
            parcel.sourceCode = "GENERAL_SENDER"
            parcel.sourceIcon = "SEND"
        }
        return parcel
    }
}

// MARK: - 合并

enum ParcelMerger {
    /// 菜鸟为主，中通/圆通补漏：同单号补取件码/驿站/最新物流，漏件直接新增。
    static func merge(cainiao: [ParcelItem],
                      carriers: [ParcelItem]) -> [ParcelItem] {
        var byMailNo: [String: ParcelItem] = [:]
        var order: [String] = []
        for parcel in cainiao {
            var p = parcel
            if p.carrierSource == nil { p.carrierSource = "菜鸟" }
            let key = p.mailNo.uppercased()
            if byMailNo[key] == nil { order.append(key) }
            byMailNo[key] = p
        }
        for carrier in carriers where carrier.isSentParcel != true {
            let key = carrier.mailNo.uppercased()
            guard var existing = byMailNo[key] else {
                order.append(key)
                byMailNo[key] = carrier
                continue
            }
            // 同单号：承运商数据补菜鸟缺口
            if existing.pickupCode.isEmpty && !carrier.pickupCode.isEmpty {
                existing.pickupCode = carrier.pickupCode
                existing.codeHidden = false
            }
            if existing.station.isEmpty { existing.station = carrier.station }
            if existing.stationAddress == nil { existing.stationAddress = carrier.stationAddress }
            if existing.latest.isEmpty { existing.latest = carrier.latest }
            if existing.time.isEmpty { existing.time = carrier.time }
            if existing.company.isEmpty { existing.company = carrier.company }
            if existing.receiver.isEmpty { existing.receiver = carrier.receiver }
            if existing.senderName == nil { existing.senderName = carrier.senderName }
            if existing.courierName == nil { existing.courierName = carrier.courierName }
            if existing.orderCreatedAt == nil { existing.orderCreatedAt = carrier.orderCreatedAt }
            if existing.stationPhone.isEmpty { existing.stationPhone = carrier.stationPhone }
            if existing.postmanMobile.isEmpty { existing.postmanMobile = carrier.postmanMobile }
            if existing.signedDate.isEmpty && carrier.isSigned { existing.signedDate = carrier.signedDate }
            if existing.receiverPhone == nil { existing.receiverPhone = carrier.receiverPhone }
            if existing.sourceDesc.isEmpty { existing.sourceDesc = carrier.sourceDesc }
            // 菜鸟没标亲友但承运商说是第三人收件时，补亲友标记与标签
            if !existing.isFriend && carrier.isFriend {
                existing.isFriend = true
                if existing.receiverRelation == nil { existing.receiverRelation = "1" }
            }
            if existing.bindingRemark == nil { existing.bindingRemark = carrier.bindingRemark }
            if existing.route.isEmpty { existing.route = carrier.route }
            if !existing.isSigned && carrier.isSigned {
                existing.status = carrier.status
                existing.statusCode = carrier.statusCode
                existing.pickupCode = ""
                existing.codeHidden = false
            } else if existing.status.isEmpty {
                existing.status = carrier.status
                existing.statusCode = carrier.statusCode
            }
            let source = carrier.carrierSource ?? carrier.sourceDesc
            if let current = existing.carrierSource, !current.contains(source) {
                existing.carrierSource = current + "+" + source
            }
            byMailNo[key] = existing
        }
        return order.compactMap { byMailNo[$0] }
    }
}

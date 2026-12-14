import Foundation
import Security

/// 中通 / 圆通官网通道客户端（逆向结论见仓库外 zto_re / yto_re 报告）。
/// 两家官网接口均明文、无请求签名，鉴权只靠 token 头；token 存 Keychain。
/// 真实登录与列表字段未经真机验证，解析全部做容错，服务端错误原样抛出便于截图定位。

enum CarrierError: LocalizedError {
    case notLoggedIn(String)
    case api(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn(let name): return "\(name)还没登录，请在「账号」里登录"
        case .api(let msg): return msg
        case .badResponse(let name): return "\(name)接口返回数据无法解析"
        }
    }
}

// MARK: - Keychain

enum TokenStore {
    static func save(_ value: String, key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8)
        else { return "" }
        return value
    }

    static func clear(key: String) { save("", key: key) }
}

// MARK: - JSON 容错工具

enum CarrierJSON {
    static func str(_ dict: [String: Any], _ keys: String...) -> String {
        for key in keys {
            if let s = dict[key] as? String {
                let v = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty && v.lowercased() != "null" { return v }
            } else if let n = dict[key] as? NSNumber {
                return n.stringValue
            }
        }
        return ""
    }

    static func dict(_ value: Any?) -> [String: Any] {
        if let d = value as? [String: Any] { return d }
        if let s = value as? String,
           let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)),
           let d = obj as? [String: Any] { return d }
        return [:]
    }

    static func list(_ value: Any?) -> [[String: Any]] {
        if let l = value as? [[String: Any]] { return l }
        if let s = value as? String,
           let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)),
           let l = obj as? [[String: Any]] { return l }
        return []
    }

    /// 在嵌套结构里找第一个非空字符串字段（token 等字段位置不确定时用）。
    static func findString(_ value: Any, keys: [String], depth: Int = 0) -> String {
        guard depth < 6 else { return "" }
        if let dict = value as? [String: Any] {
            let direct = str(dict, keys[0])
            if !direct.isEmpty { return direct }
            for key in keys.dropFirst() {
                let v = str(dict, key)
                if !v.isEmpty { return v }
            }
            for v in dict.values {
                let found = findString(v, keys: keys, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        } else if let list = value as? [Any] {
            for v in list {
                let found = findString(v, keys: keys, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        return ""
    }

    static func items(from json: [String: Any]) -> [[String: Any]] {
        for container in [json, dict(json["result"]), dict(json["data"]),
                          dict(dict(json["data"])["data"])] {
            for key in ["items", "list", "records", "rows", "data"] {
                let found = list(container[key])
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    static func total(from json: [String: Any]) -> Int {
        for container in [json, dict(json["result"]), dict(json["data"])] {
            for key in ["totalCount", "total", "count"] {
                if let n = container[key] as? NSNumber { return n.intValue }
                if let s = container[key] as? String, let n = Int(s) { return n }
            }
        }
        return 0
    }

    static func cleanPickupCode(_ raw: String) -> String {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty || v.contains("暂无") || v.lowercased() == "null" { return "" }
        return v
    }
}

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

private let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

// MARK: - 中通

/// 官网网关 hdgateway.zto.com，明文 JSON POST，x-token 头鉴权，无签名。
/// 登录：密码登录免滑块（首选）；短信发码需顶象滑块，改走官网 WebView 登录后取 cookie。
actor ZTOClient {
    static let shared = ZTOClient()
    private let session = carrierSession()
    private let base = "https://hdgateway.zto.com"

    static var token: String { TokenStore.load(key: "ztoToken") }
    static var isLoggedIn: Bool { !token.isEmpty }
    static var phone: String {
        get { UserDefaults.standard.string(forKey: "ztoPhone") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "ztoPhone") }
    }

    static func saveToken(_ token: String, phone: String) {
        TokenStore.save(token, key: "ztoToken")
        if !phone.isEmpty { Self.phone = phone }
    }

    static func logout() {
        TokenStore.clear(key: "ztoToken")
        phone = ""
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
            let token = Self.token
            guard !token.isEmpty else { throw CarrierError.notLoggedIn("中通") }
            req.setValue(token, forHTTPHeaderField: "x-token")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("中通") }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CarrierError.api("中通\(path) HTTP \(http.statusCode)："
                + (String(data: data.prefix(200), encoding: .utf8) ?? ""))
        }
        let status = json["status"] as? Bool ?? true
        if !status || http.statusCode != 200 {
            let code = CarrierJSON.str(json, "statusCode", "code")
            let message = CarrierJSON.str(json, "message", "msg")
            if code == "S208" || http.statusCode == 401 {
                throw CarrierError.api("中通登录已过期（\(code) \(message)），请重新登录")
            }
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
        Self.saveToken(token, phone: phone)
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
        Self.saveToken(token, phone: phone)
    }

    /// 收件 + 寄件：服务端限制单窗口时间跨度 ≤90 天（E0100），
    /// 按 60 天一段 × 3 段连续窗口拉取（覆盖近 180 天），段内分页，段间按运单号去重。
    func parcels() async throws -> (receive: [ParcelItem], sent: [ParcelItem]) {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let now = Date()
        let day: TimeInterval = 24 * 3600
        // [近60天, 60~120天, 120~180天]，边界首尾相接不重不漏（重复件靠去重兜底）
        let windows: [(start: Date, end: Date)] = (0..<3).map { i in
            (start: now.addingTimeInterval(-Double((i + 1) * 60) * day),
             end: now.addingTimeInterval(-Double(i * 60) * day))
        }

        func fetch(path: String, extra: [String: Any], sent: Bool) async throws -> [ParcelItem] {
            var seen = Set<String>()
            var all: [ParcelItem] = []
            for window in windows {
                var windowRawCount = 0
                for page in 1...20 {
                    var body = extra
                    body["startTime"] = fmt.string(from: window.start)
                    body["endTime"] = fmt.string(from: window.end)
                    body["keyword"] = ""
                    body["pageIndex"] = page
                    body["pageSize"] = 50
                    let json = try await post(path, body: body)
                    let items = CarrierJSON.items(from: json)
                    windowRawCount += items.count
                    for item in items {
                        guard let parcel = Self.parse(item, sent: sent),
                              seen.insert(parcel.mailNo.uppercased()).inserted
                        else { continue }
                        all.append(parcel)
                    }
                    let total = CarrierJSON.total(from: json)
                    if items.isEmpty || items.count < 50
                        || (total > 0 && windowRawCount >= total) {
                        break
                    }
                }
            }
            return all
        }

        // 收件列表参数与中通微信小程序抓包一致（2026-12-14 用户抓包实证）：
        // statusList:[] + contactLabelValues:[] + loadMore:false，
        // 不带 billStatus / needContactsInternal。抓包响应含亲情号件
        // （contactTag 非空、isReceiver=false），证明这套参数下发亲友件。
        // 注意抓包 token 是小程序渠道、App 用官网渠道 token，亲情号绑定在
        // 账号体系，理论上同数据，但官网 token 是否下发亲友件未经实证，
        // 以真机刷新结果为准，不要据此写死结论。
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
    func detail(mailNo: String) async throws
        -> (pickupCode: String, station: String, stationAddress: String, nodes: [TraceNode]) {
        let json = try await post("/getOrderBillDetailForPC", body: ["billCode": mailNo])
        let result = CarrierJSON.dict(json["result"])
        let info = CarrierJSON.dict(result["orderDetailInfo"])
        let pick = CarrierJSON.dict(info["pickAgent"])
        var nodes = Self.nodes(from: CarrierJSON.list(info["traces"]))
        if nodes.isEmpty {
            nodes = Self.nodes(from: CarrierJSON.list(result["traces"]))
        }
        return (CarrierJSON.cleanPickupCode(CarrierJSON.str(pick, "pickCode")),
                CarrierJSON.str(pick, "agentName"),
                CarrierJSON.str(pick, "agentAddress"),
                nodes)
    }

    func trace(mailNo: String) async throws -> [TraceNode] {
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
        let nodes = traces.compactMap { t -> TraceNode? in
            let text = CarrierJSON.str(t, "traceDesc", "desc", "description",
                                       "traceTypeDesc", "content", "remark")
            guard !text.isEmpty else { return nil }
            return TraceNode(time: CarrierJSON.str(t, "traceTime", "time", "scanTime"),
                             text: text)
        }
        if nodes.allSatisfy({ $0.time.count >= 10 }) {
            return nodes.sorted { $0.time > $1.time }
        }
        return nodes.reversed()
    }

    private static func parse(_ item: [String: Any], sent: Bool) -> ParcelItem? {
        let mailNo = CarrierJSON.str(item, "billCode", "mailNo", "waybillCode", "billNo")
        guard !mailNo.isEmpty else { return nil }
        let latest = CarrierJSON.dict(item["latestTrace"])
        let pick = CarrierJSON.dict(item["pickAgent"])
        let typeCode = CarrierJSON.str(latest, "traceTypeCode")
        var status = CarrierJSON.str(latest, "traceTypeDesc", "traceDesc")
        if status.isEmpty { status = CarrierJSON.str(item, "billStatusDesc", "statusDesc", "status") }
        var statusCode = ""
        if typeCode == "5" || status.contains("到站") || status.contains("待取") {
            status = "待取件"; statusCode = "ARRIVED"
        } else if typeCode == "6" || status.contains("签收") {
            status = "已签收"; statusCode = "SIGN"
        }
        let sendCity = CarrierJSON.str(item, "sendCity", "senderCity", "sendCityName")
        let receiveCity = CarrierJSON.str(item, "receiveCity", "receiverCity", "receiveCityName")
        var parcel = ParcelItem(
            mailNo: mailNo,
            company: "中通快递",
            status: status,
            title: CarrierJSON.str(item, "goodsName", "itemName", "title"),
            station: CarrierJSON.str(pick, "agentName"),
            pickupCode: statusCode == "SIGN" ? ""
                : CarrierJSON.cleanPickupCode(CarrierJSON.str(pick, "pickCode")),
            statusCode: statusCode,
            receiver: CarrierJSON.str(item, "receiveName", "receiverName"),
            latest: CarrierJSON.str(latest, "traceDesc", "desc", "description"),
            time: CarrierJSON.str(latest, "traceTime", "time"),
            route: [sendCity, receiveCity].filter { !$0.isEmpty }.joined(separator: " → "),
            consignDate: CarrierJSON.str(item, "createTime", "orderCreateTime", "sendTime")
        )
        parcel.sourceDesc = "中通"
        parcel.carrierSource = "中通"
        parcel.isSentParcel = sent
        if !sent {
            // 官网 JS: thirdPerson = !isReceiver。收件人不是本人账号手机号
            // 的包裹（亲友/代收）isReceiver=false，映射为亲友件标记。
            let role = CarrierJSON.dict(item["orderRole"])
            let isReceiver = CarrierJSON.str(item, "isReceiver")
            let roleReceiver = CarrierJSON.str(role, "isReceiver")
            let flag = !isReceiver.isEmpty ? isReceiver : roleReceiver
            if flag == "0" || flag.lowercased() == "false" {
                parcel.isFriend = true
                parcel.receiverRelation = "1"
            } else if flag == "1" || flag.lowercased() == "true" {
                parcel.receiverRelation = "0"
            }
            // 亲情号/联系人标签：抓包实证亲友件 contactTag="家人"、
            // isReceiver=false。contactTag 非空即亲友件，标签本身
            // （如「家人」）存 bindingRemark 在详情页显示。
            let contactTag = CarrierJSON.str(item, "contactTag")
            if !contactTag.isEmpty {
                parcel.isFriend = true
                parcel.receiverRelation = "1"
                parcel.bindingRemark = contactTag
            }
        }
        parcel.stationAddress = {
            let a = CarrierJSON.str(pick, "agentAddress")
            return a.isEmpty ? nil : a
        }()
        if sent {
            parcel.sourceCode = "GENERAL_SENDER"
            parcel.sourceIcon = "SEND"
        }
        return parcel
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

    static var token: String { TokenStore.load(key: "ytoToken") }
    static var isLoggedIn: Bool { !token.isEmpty }
    static var phone: String {
        get { UserDefaults.standard.string(forKey: "ytoPhone") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "ytoPhone") }
    }

    static func logout() {
        TokenStore.clear(key: "ytoToken")
        phone = ""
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
            let token = Self.token
            guard !token.isEmpty else { throw CarrierError.notLoggedIn("圆通") }
            req.setValue(token, forHTTPHeaderField: "jwt-token")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CarrierError.badResponse("圆通") }
        // 响应头续存新 token
        if let newToken = http.value(forHTTPHeaderField: "jwt-token"), !newToken.isEmpty {
            TokenStore.save(newToken, key: "ytoToken")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        if http.statusCode != 200 {
            let dict = json as? [String: Any] ?? [:]
            let code = CarrierJSON.str(dict, "code", "statusCode")
            var message = CarrierJSON.str(dict, "message", "msg")
            if message.isEmpty {
                message = String(data: data.prefix(160), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            if code == "10001" || http.statusCode == 401 {
                throw CarrierError.api("圆通登录已过期（\(code) \(message)），请重新登录")
            }
            throw CarrierError.api("圆通\(path) 返回 \(code) \(message)（HTTP \(http.statusCode)）")
        }
        if let dict = json as? [String: Any] {
            let code = CarrierJSON.str(dict, "code")
            let okCodes = ["", "0", "200", "success", "SUCCESS"]
            if !okCodes.contains(code) {
                let message = CarrierJSON.str(dict, "message", "msg")
                if code == "10001" {
                    throw CarrierError.api("圆通登录已过期（\(code) \(message)），请重新登录")
                }
                throw CarrierError.api("圆通\(path) 返回 \(code) \(message)")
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
        TokenStore.save(token, key: "ytoToken")
        Self.phone = phone
    }

    func parcels() async throws -> (receive: [ParcelItem], sent: [ParcelItem]) {
        var receive: [ParcelItem] = []
        for page in 1...20 {
            let (json, _) = try await request(
                "/ec/order/queryRecieveOrderListByDc",
                body: ["pageNo": page, "limit": 50, "receiverPhone": Self.phone])
            let dict = json as? [String: Any] ?? [:]
            let items = CarrierJSON.items(from: dict)
            receive += items.compactMap { Self.parse($0, sent: false) }
            let total = CarrierJSON.total(from: dict)
            if items.isEmpty || (total > 0 && receive.count >= total) { break }
        }
        var sent: [ParcelItem] = []
        for page in 1...20 {
            let (json, _) = try await request(
                "/ec/order/orderList",
                body: ["pageNo": page, "limit": 50, "flag": 0])
            let dict = json as? [String: Any] ?? [:]
            let items = CarrierJSON.items(from: dict)
            sent += items.compactMap { Self.parse($0, sent: true) }
            let total = CarrierJSON.total(from: dict)
            if items.isEmpty || (total > 0 && sent.count >= total) { break }
        }
        return (receive, sent)
    }

    func trace(mailNo: String) async throws -> [TraceNode] {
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

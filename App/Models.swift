import Foundation

struct ParcelItem: Identifiable, Codable, Hashable {
    var mailNo: String
    var company: String
    var status: String
    var title: String
    var station: String
    var pickupCode: String
    var codeHidden: Bool = false  // 接口返回 needSms：已到站但取件码不下发
    var statusCode: String = ""   // packageStatus 原始码，如 SIGN
    var isFriend: Bool = false    // 亲友件
    var receiver: String = ""     // 收件人（接口下发时）
    var imageURL: String = ""
    var latest: String = ""       // 最新一条物流
    var time: String = ""         // logisticsGmtModified
    var signedDate: String = ""
    var logoURL: String = ""      // partnerLogoUrl
    var sourceDesc: String = ""   // pkgSourceDesc 天猫/闲鱼/末端非淘
    var route: String = ""        // senderAddr → receiverAddr
    var consignDate: String = ""  // 揽收时间
    var eta: String = ""          // deliveryDate 承运商预计送达
    var goodsNum: Int = 0
    var stationPhone: String = "" // packageStation.mobile
    var officeTime: String = ""   // packageStation.officeTime
    var postmanMobile: String = "" // 快递员手机
    var detailAddress: String = "" // featureObj.combineReceiverAddress
    var coordinate: String = ""    // 订单关联坐标，并非物流实时位置
    // 新字段使用 Optional，兼容已有 JSON 缓存。
    var carrierCode: String? = nil
    var sourceCode: String? = nil
    var bindingRemark: String? = nil
    var receiverPhone: String? = nil // 保留接口返回号码，不进行二次脱敏
    var receiverRelation: String? = nil
    var stationAddress: String? = nil
    var stationCoordinate: String? = nil
    var shopName: String? = nil // 店铺名或 sellerNick 原值
    var sourceIcon: String? = nil // featureObj.iconFromSource
    var tradeStatus: String? = nil // 订单交易状态，不等同于物流签收
    var senderName: String? = nil // 寄件方，不冒充商品或店铺
    var courierName: String? = nil
    var orderCreatedAt: String? = nil // 订单创建时间，不等同揽收时间
    var carrierSource: String? = nil // 数据来源渠道：菜鸟 / 顺丰 / 京东 / 拼多多 / 丰巢 / 中通 / 圆通 / 小米 / 华为 等
    var isSentParcel: Bool? = nil // true = 我寄出的包裹（中通/圆通寄件列表）
    var orderId: String? = nil // 平台订单号（如 jd:xxx / pdd:xxx / mi:xxx / hw:xxx / fc:xxx）
    var boxSpot: String? = nil // 快递柜格口位置（丰巢等）

    var id: String {
        let base = mailNo.isEmpty ? (orderId ?? "") : mailNo
        return base + (isSentParcel == true ? "-sent" : "")
    }
    var displayTrackingNumber: String {
        if !mailNo.isEmpty { return mailNo }
        if let orderId, let idx = orderId.firstIndex(of: ":") {
            let suffix = String(orderId[orderId.index(after: idx)...])
            if !suffix.isEmpty { return "订单 " + suffix }
        }
        return ""
    }
    var signedSortKey: String {
        signedDate.isEmpty ? time : signedDate
    }
    var isArrived: Bool {
        guard !isSigned else { return false }
        return !pickupCode.isEmpty || codeHidden
            || ["待取件", "待领取", "已到驿站", "已入库"].contains(status)
    }
    var receiverDisplay: String {
        [receiver, bindingRemark ?? "", receiverPhone ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private static let negativeSignedWords = [
        "未签收", "待签收", "拒签", "拒收", "拒绝签收", "签收失败",
        "签收异常", "签收中", "未妥投", "未送达", "未取件", "待取件",
        "待确认签收", "未完成", "待完成", "部分完成", "待收货", "等待收货"
    ]
    private static let signedCodes: Set<String> = [
        "SIGN", "SIGNED", "DELIVERED", "FINISH", "FINISHED", "DONE", "RECEIVED"
    ]
    private static let exactSignedDescriptions: Set<String> = [
        "签收", "完成", "已完成", "订单完成", "交易完成",
        "服务完成", "配送完成", "送达", "已送达", "已收货"
    ]
    private static let signedDescriptionKeywords = [
        "已签收", "本人签收", "代签收", "签收成功", "已取件", "妥投"
    ]

    var isSigned: Bool {
        let code = statusCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let description = status.trimmingCharacters(in: .whitespacesAndNewlines)
        // 未签收、拒收、签收失败、未完成等描述不能按“包含签收/完成”直接归类。
        if Self.negativeSignedWords.contains(where: { description.contains($0) }) { return false }
        if Self.signedCodes.contains(code) { return true }
        return Self.exactSignedDescriptions.contains(description)
            || Self.signedDescriptionKeywords.contains(where: { description.contains($0) })
    }
    var isDelivering: Bool {
        guard !isSigned && !isArrived else { return false }
        let code = statusCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if code == "DELIVERING" { return true }
        let desc = status.trimmingCharacters(in: .whitespacesAndNewlines)
        if desc.contains("待派") || desc.contains("未派") { return false }
        return desc.contains("派送") || desc.contains("派件")
    }
    var statusText: String {
        if isSigned { return "已签收" }
        return status == statusCode ? "" : status
    }
}

/// 手动查询成功后自动保存的包裹。
struct ManualParcel: Identifiable, Codable, Hashable {
    var mailNo: String
    var company: String
    var status: String
    var latest: String
    var updatedAt: Date
    var id: String { mailNo }
}

enum ManualStore {
    private static let key = "manualParcels"
    static func load() -> [ManualParcel] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([ManualParcel].self, from: data)
        else { return [] }
        return list
    }
    static func save(_ list: [ManualParcel]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    static func upsert(_ item: ManualParcel) {
        var list = load().filter { $0.mailNo != item.mailNo }
        list.insert(item, at: 0)
        save(list)
    }
    static func remove(mailNo: String) {
        save(load().filter { $0.mailNo != mailNo })
    }
}

struct TraceNode: Identifiable, Hashable, Sendable {
    var time: String
    var text: String
    var id: String { time + text }
}

enum MtopError: LocalizedError {
    case sessionExpired
    case noLogin
    case api(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .sessionExpired: return "登录已过期，请重新登录淘宝账号"
        case .noLogin: return "还没登录，请先登录淘宝账号"
        case .api(let ret): return "接口返回：\(ret)"
        case .badResponse: return "接口返回数据无法解析"
        }
    }
}


/// URLSession can surface task cancellation as NSURLErrorDomain/-999 instead of
/// CancellationError. Keep this classification independent of localized messages.
enum RequestCancellation {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    static func rethrowIfCancelled(_ error: Error) throws {
        if Task.isCancelled || isCancellation(error) { throw CancellationError() }
    }
}

enum TrackingNumber {
    static func normalize(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func isValid(_ input: String) -> Bool {
        let value = normalize(input)
        return (4...64).contains(value.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || $0 == 45
        }
    }
}


/// Only idempotent reads may use this bounded retry policy. Authentication,
/// verification, SMS, rate-limit and application errors are not retried.
enum ReadRequestPolicy {
    static func retryableHTTP(_ code: Int) -> Bool {
        [502, 503, 504].contains(code)
    }

    static func retryableError(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain &&
            [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost,
             NSURLErrorCannotConnectToHost].contains(ns.code)
    }

    static func retryDelay() async throws {
        try Task.checkCancellation()
        try await Task.sleep(nanoseconds: 800_000_000)
    }
}

/// A bounded pagination decision based on the actual raw page size.
enum ReadPagination {
    static func hasMore(page: Int, rawCount: Int, pageSize: Int,
                        accumulated: Int, totalPages: Int?, totalCount: Int?) -> Bool {
        if let pages = totalPages, pages > 0 { return page < pages }
        if let count = totalCount, count >= 0 { return accumulated < count }
        return rawCount >= pageSize
    }
}


/// Ordered, session-local selection shared across package channels and manual records.
struct TrackingNumberSelection {
    private(set) var numbers: [String] = []

    private static func cleaned(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func key(_ value: String) -> String {
        cleaned(value).uppercased()
    }

    static func isSelectable(_ value: String) -> Bool {
        let number = cleaned(value)
        return !number.isEmpty && number.rangeOfCharacter(from: .newlines) == nil
    }

    var count: Int { numbers.count }
    var clipboardText: String { numbers.joined(separator: "\n") }

    func contains(_ value: String) -> Bool {
        let key = Self.key(value)
        return numbers.contains { Self.key($0) == key }
    }

    mutating func toggle(_ value: String) {
        guard Self.isSelectable(value) else { return }
        if contains(value) {
            remove([value])
        } else {
            numbers.append(Self.cleaned(value))
        }
    }

    mutating func add(_ values: [String]) {
        var seen = Set(numbers.map { Self.key($0) })
        for value in values where Self.isSelectable(value) {
            if seen.insert(Self.key(value)).inserted {
                numbers.append(Self.cleaned(value))
            }
        }
    }

    mutating func remove(_ values: [String]) {
        let keys = Set(values.map { Self.key($0) })
        numbers.removeAll { keys.contains(Self.key($0)) }
    }

    mutating func clear() { numbers.removeAll() }
}


struct StationParcelGroup: Identifiable {
    let id: String
    let parcels: [ParcelItem]
}

enum ParcelPresentation {
    static func stationGroups(_ parcels: [ParcelItem]) -> [StationParcelGroup] {
        let groups = Dictionary(grouping: parcels) { item -> String in
            let station = item.station.trimmingCharacters(in: .whitespacesAndNewlines)
            return station.isEmpty ? "未识别驿站" : station
        }
        return groups.keys.sorted().map { StationParcelGroup(id: $0, parcels: groups[$0] ?? []) }
    }

    static func selectedPickupCodes(_ numbers: [String], parcels: [ParcelItem]) -> [String] {
        let valid = parcels.filter { !$0.isSigned && $0.isSentParcel != true && !$0.pickupCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let byNumber = Dictionary(valid.map { ($0.mailNo.uppercased(), $0.pickupCode) }, uniquingKeysWith: { first, _ in first })
        return numbers.compactMap { byNumber[$0.uppercased()] }
    }

    static func archivable(_ numbers: [String], parcels: [ParcelItem]) -> Set<String> {
        let chosen = Set(numbers.map { $0.uppercased() })
        return Set(parcels.filter { $0.isSigned && !($0.mailNo.isEmpty) && chosen.contains($0.mailNo.uppercased()) }.map { $0.mailNo.uppercased() })
    }
}

enum ParcelArchives {
    private static let storageKey = "hiddenSigned.v2"
    private static let legacyKey = "hiddenSigned"

    static func normalized(_ mailNo: String) -> String {
        mailNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func load(scope: String) -> Set<String> {
        guard !scope.isEmpty else { return [] }
        let map = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: [String]] ?? [:]
        if let scoped = map[scope] {
            return Set(scoped.map(normalized).filter { !$0.isEmpty })
        }
        // 首次迁移旧版全局归档记录到当前账号组合并清理旧键。
        if let legacy = UserDefaults.standard.string(forKey: legacyKey), !legacy.isEmpty {
            let migrated = Set(legacy.split(separator: ",").map { normalized(String($0)) }.filter { !$0.isEmpty })
            save(migrated, scope: scope)
            UserDefaults.standard.removeObject(forKey: legacyKey)
            return migrated
        }
        return []
    }

    static func save(_ items: Set<String>, scope: String) {
        guard !scope.isEmpty else { return }
        var map = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: [String]] ?? [:]
        let cleaned = items.map(normalized).filter { !$0.isEmpty }.sorted()
        if cleaned.isEmpty {
            map.removeValue(forKey: scope)
        } else {
            map[scope] = cleaned
        }
        UserDefaults.standard.set(map, forKey: storageKey)
    }
}

enum ParcelNotes {
    private static let storageKey = "parcelNotes.v1"
    static func key(scope: String, mailNo: String) -> String { scope + "|" + mailNo.uppercased() }
    static func normalized(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }
    static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String] ?? [:]
    }
    static func save(_ notes: [String: String]) { UserDefaults.standard.set(notes, forKey: storageKey) }
}

import Foundation

enum ParcelFilterGroup: String, CaseIterable, Identifiable {
    case kind = "包裹类型"
    case owner = "包裹所属"
    case logistics = "物流状态"
    case trade = "交易状态"
    case carrier = "快递公司"
    case source = "电商及包裹来源"
    case recipient = "收件人及绑定号码"
    var id: String { rawValue }

    func values(for parcel: ParcelItem) -> Set<String> {
        let code = parcel.statusCode.uppercased()
        let description = parcel.status
        switch self {
        case .kind:
            var kinds = Set<String>()
            let icon = (parcel.sourceIcon ?? "").uppercased()
            let source = (parcel.sourceCode ?? "").uppercased()
            if parcel.isSentParcel == true || ["SEND", "SENDER"].contains(icon) || source == "GENERAL_SENDER" {
                kinds.insert("寄件")
            } else if parcel.isSentParcel == false
                        || ["RECEIVE", "RECEIVER"].contains(icon)
                        || ["GENERAL_RECEIVER", "STATIONUNTAO"].contains(source)
                        || (["TMALL", "TAOBAO", "XIANYU", "XIAOHONGSHU"].contains(source) && parcel.receiverRelation != nil) {
                kinds.insert("收件")
            }
            if !parcel.isSigned && (["STAGNANT", "STALLED"].contains(code)
                || description.contains("停滞") || description.contains("滞留")) {
                kinds.insert("停滞件")
            }
            return kinds.isEmpty ? ["未识别"] : kinds
        case .owner:
            if parcel.isFriend || parcel.receiverRelation == "1" { return ["亲友"] }
            if parcel.receiverRelation == "0" { return ["我的"] }
            return ["未识别"]
        case .logistics:
            if parcel.isSigned { return ["已签收"] }
            if parcel.isArrived { return ["待取件"] }
            if code == "DELIVERING" || description.contains("派送中") || description.contains("正在派送") {
                return ["派送中"]
            }
            if ["WAIT_SEND", "WAIT_CONSIGN", "WAIT_DELIVERY", "CREATED"].contains(code)
                || ["待发货", "待揽收", "等待发货", "等待揽收"].contains(description) {
                return ["待发货"]
            }
            if ["TRANSPORT", "IN_TRANSIT", "GOT", "COLLECTED", "TRANSIT", "TRANSPORTING"].contains(code)
                || description.contains("运输中") || description.contains("运输途中") || description == "已揽收" {
                return ["运输中"]
            }
            return ["其他状态"]
        case .trade:
            // 交易状态仅适用于具有电商交易语义的淘宝、天猫和闲鱼来源。
            // 优先采用上游来源编码，仅在缺失时兼容显示名称或来源图标。
            let source = (parcel.sourceCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let icon = (parcel.sourceIcon ?? "").uppercased()
            let platforms = ["TAOBAO", "TMALL", "XIANYU"]
            let supported = source.isEmpty
                ? (["淘宝", "天猫", "闲鱼"].contains(parcel.sourceDesc) || platforms.contains(icon))
                : platforms.contains(source)
            guard supported else { return [] }
            let trade = (parcel.tradeStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if ["REFUND_SUCCESS", "退款成功"].contains(trade) { return ["退款成功"] }
            if ["TRADE_FINISHED", "CONFIRM_RECEIPT", "已确认收货"].contains(trade) { return ["已确认收货"] }
            return []
        case .carrier:
            return parcel.company.isEmpty ? [] : [parcel.company]
        case .source:
            return parcel.sourceDesc.isEmpty ? [] : [parcel.sourceDesc]
        case .recipient:
            return parcel.receiverDisplay.isEmpty ? [] : [parcel.receiverDisplay]
        }
    }

    func options(in parcels: [ParcelItem]) -> [String] {
        let actual = Set(parcels.flatMap { values(for: $0) })
        switch self {
        case .kind: return ["收件", "寄件", "停滞件", "未识别"]
        case .owner: return ["我的", "亲友", "未识别"]
        case .logistics: return ["待取件", "派送中", "运输中", "待发货", "已签收", "其他状态"]
        case .trade: return ["退款成功", "已确认收货"]
        default: return actual.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }
}

/// 同一分组 OR，不同分组 AND；缺少数据时不猜测交易或物流状态。
struct ParcelFilter: Equatable {
    private(set) var selections: [ParcelFilterGroup: Set<String>] = [:]

    var count: Int { selections.values.reduce(0) { $0 + $1.count } }
    var isEmpty: Bool { count == 0 }

    func selected(_ group: ParcelFilterGroup, _ value: String) -> Bool {
        selections[group]?.contains(value) == true
    }

    mutating func toggle(_ group: ParcelFilterGroup, _ value: String) {
        var values = selections[group] ?? []
        if values.contains(value) { values.remove(value) } else { values.insert(value) }
        if values.isEmpty { selections.removeValue(forKey: group) } else { selections[group] = values }
    }

    func matches(_ parcel: ParcelItem) -> Bool {
        selections.allSatisfy { group, values in
            values.isEmpty || !values.isDisjoint(with: group.values(for: parcel))
        }
    }
}


/// 包裹所属的登录渠道，与快递公司及电商来源不同。
enum ParcelAccountSource: String, CaseIterable, Identifiable {
    case cainiao = "菜鸟（淘宝）"
    case jd = "京东账号"
    case pdd = "拼多多账号"
    case sf = "顺丰账号"
    case fc = "丰巢账号"
    case zto = "中通账号"
    case yto = "圆通账号"
    case mi = "小米商城"
    case hw = "华为商城"
    case unknown = "未识别账号"

    var id: String { rawValue }

    static func sources(for parcel: ParcelItem) -> Set<ParcelAccountSource> {
        let tokens = (parcel.carrierSource ?? "")
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var result = Set<ParcelAccountSource>()
        for token in tokens {
            switch token {
            case "菜鸟": result.insert(.cainiao)
            case "京东": result.insert(.jd)
            case "拼多多": result.insert(.pdd)
            case "顺丰": result.insert(.sf)
            case "丰巢": result.insert(.fc)
            case "中通": result.insert(.zto)
            case "圆通": result.insert(.yto)
            case "小米", "小米商城": result.insert(.mi)
            case "华为", "华为商城": result.insert(.hw)
            default: break
            }
        }
        return result.isEmpty ? [.unknown] : result
    }

    func matches(_ parcel: ParcelItem) -> Bool {
        Self.sources(for: parcel).contains(self)
    }
}

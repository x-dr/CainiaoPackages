import Foundation

/// 纯数据解析，不依赖网络或 WebKit，可用脱敏样例独立回归测试。
enum ParcelParser {
    static func parse(_ pkg: [String: Any]) -> ParcelItem? {
        let mail = str(pkg, "mailNo", "mail_no")
        guard !mail.isEmpty else { return nil }
        let station = object(pkg["packageStation"])
        let feature = object(pkg["featureObj"])
        let business = list(pkg["guoguoBizPackInfoList"])
        let fallbackBusiness = business.isEmpty ? list(pkg["guoguoBizPackInfoListJson"]) : business
        let biz = fallbackBusiness.first {
            str(object($0["feature"]), "mailNo").caseInsensitiveCompare(mail) == .orderedSame
        } ?? fallbackBusiness.first ?? [:]
        let bizFeature = object(biz["feature"])
        let items = list(pkg["packageItem"]) + list(biz["packageItem"])
        let rawCode = first([
            str(station, "authCode", "pickUpCode", "pickupCode"),
            str(feature, "stationOrderPickUpCode")
        ])
        let cleaned = rawCode.replacingOccurrences(of: "取件码", with: "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":：")))
        let hidden = ["needsms", "need_sms"].contains(cleaned.lowercased())
        let invalid = ["", "0", "-1", "needsms", "need_sms", "null", "none", "true", "false"]
        // 显式 false 表示不应展示取件码；不把布尔字段当作取件码。
        let visible = bool(pkg["showPickupCode"]) != false && bool(station["showAuthCode"]) != false
        let relation = str(feature, "receiverPhoneRelation")
        let source = first([str(pkg, "pkgSource"), str(biz, "pkgSource")])
        let sourceName = first([str(pkg, "pkgSourceDesc"), str(biz, "pkgSourceDesc"),
                                ["TMALL": "天猫", "TAOBAO": "淘宝", "XIANYU": "闲鱼",
                                 "STATIONUNTAO": "末端非淘包裹", "GENERAL_RECEIVER": "普通收件",
                                 "GUOGUO_QUERY": "菜鸟", "XIAOHONGSHU": "小红书"][source] ?? ""])
        let sender = first([str(pkg, "senderAddr"), str(biz, "senderAddr")])
        let receiverCity = first([str(pkg, "receiverAddr"), str(biz, "receiverAddr")])
        var result = ParcelItem(
            mailNo: mail,
            company: first([str(pkg, "partnerName", "cpName", "companyName"),
                            str(object(pkg["cpInfo"]), "cpName", "name")]),
            status: str(pkg, "logisticsStatusDesc", "statusDesc", "status"),
            title: first([str(feature, "recommendPackageTitle")] + items.map { str($0, "itemTitle") }),
            station: str(station, "stationName", "pointName", "name"),
            pickupCode: visible && !invalid.contains(cleaned.lowercased()) ? String(cleaned.prefix(50)) : "",
            codeHidden: hidden && bool(station["stationPackage"]) != false,
            statusCode: str(pkg, "logisticsStatus", "packageStatus", "status"),
            isFriend: relation == "1",
            receiver: first([str(pkg, "receiverName"), str(biz, "receiverName")]),
            imageURL: imageURL(first(items.map { str($0, "itemPic") })),
            latest: first([str(pkg, "lastLogisticDetail"), str(pkg, "structureLogisticDetail")]),
            time: str(pkg, "logisticsGmtModified", "logisticsGmtCreated"),
            signedDate: str(pkg, "signedDate"),
            logoURL: imageURL(str(pkg, "partnerLogoUrl")),
            sourceDesc: sourceName,
            route: [sender, receiverCity].filter { !$0.isEmpty }.joined(separator: " → "),
            consignDate: first([str(pkg, "consignDate"), str(biz, "consignDate")]),
            eta: str(pkg, "deliveryDate"),
            goodsNum: Int(first([str(pkg, "goodsNum"), str(biz, "goodsNum")])) ?? 0,
            stationPhone: str(station, "mobile"),
            officeTime: str(station, "officeTime"),
            postmanMobile: str(pkg, "postmanMobile"),
            detailAddress: str(feature, "combineReceiverAddress"),
            coordinate: coordinate(str(bizFeature, "latitude"), str(bizFeature, "longitude")) ?? ""
        )
        result.carrierCode = optional(first([str(pkg, "partnerCode"), str(bizFeature, "cpCode")]))
        result.sourceCode = optional(source)
        result.sourceIcon = optional(str(feature, "iconFromSource"))
        result.tradeStatus = optional(first([str(bizFeature, "tradeStatus"),
                                              str(biz, "tradeStatus"), str(pkg, "tradeStatus")]))
        if ["TMALL", "TAOBAO"].contains(source.uppercased()) || ["天猫", "淘宝"].contains(sourceName) {
            result.shopName = optional(first([
                str(pkg, "shopName", "sellerShopName", "storeName"),
                str(feature, "shopName", "sellerShopName", "storeName"),
                str(biz, "shopName", "sellerShopName", "storeName"),
                str(bizFeature, "shopName", "sellerShopName", "storeName"),
                str(bizFeature, "sellerNick"), str(biz, "sellerNick"),
                str(feature, "sellerNick"), str(pkg, "sellerNick")
            ]))
        }
        result.bindingRemark = optional(str(feature, "bindingRemark"))
        result.receiverPhone = optional(first([str(pkg, "receiverTel"), str(biz, "receiverTel"),
                                                  str(station, "contactPhone")]))
        result.receiverRelation = ["0", "1"].contains(relation) ? relation : nil
        result.stationAddress = optional(str(station, "stationDeliveryAddress")
            .replacingOccurrences(of: "^^^", with: ""))
        // 驿站样本采用 1e5 缩放整数；同时兼容普通小数坐标。
        result.stationCoordinate = coordinate(str(station, "stationLat"), str(station, "stationLng"), scaled: true)
        if result.isSigned {
            result.pickupCode = ""
            result.codeHidden = false
        }
        return result
    }

    private static func str(_ dict: [String: Any], _ keys: String...) -> String {
        for key in keys {
            let raw: String
            if let s = dict[key] as? String { raw = s }
            else if let n = dict[key] as? NSNumber { raw = n.stringValue }
            else { continue }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && value.lowercased() != "null" { return value }
        }
        return ""
    }

    private static func json(_ value: Any?) -> Any? {
        guard let s = value as? String else { return value }
        return try? JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed])
    }

    private static func object(_ value: Any?) -> [String: Any] {
        json(value) as? [String: Any] ?? [:]
    }

    private static func list(_ value: Any?) -> [[String: Any]] {
        json(value) as? [[String: Any]] ?? []
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let s = value as? String {
            switch s.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        return (value as? NSNumber)?.boolValue
    }

    private static func first(_ values: [String]) -> String {
        values.first(where: { !$0.isEmpty }) ?? ""
    }

    private static func optional(_ value: String) -> String? { value.isEmpty ? nil : value }

    private static func imageURL(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if raw.hasPrefix("https://") { return raw }
        if raw.hasPrefix("http://") { return "https://" + String(raw.dropFirst(7)) }
        if raw.hasPrefix("//") { return "https:" + raw }
        if raw.hasPrefix("i") { return "https://img.alicdn.com/imgextra/" + raw }
        return ""
    }

    private static func coordinate(_ lat: String, _ lng: String, scaled: Bool = false) -> String? {
        guard var y = Double(lat), var x = Double(lng), y.isFinite, x.isFinite else { return nil }
        if scaled && (abs(y) > 90 || abs(x) > 180) && !lat.contains(".") && !lng.contains(".") {
            y /= 100_000
            x /= 100_000
        }
        guard abs(y) <= 90, abs(x) <= 180, y != 0 || x != 0 else { return nil }
        return "\(y),\(x)"
    }
}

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

    /// An explicitly empty array is valid; a missing or malformed array is not.
    static func page(from json: [String: Any]) -> (items: [[String: Any]], totalPages: Int?, totalCount: Int?)? {
        let containers = [dict(json["result"]), dict(dict(json["data"])["data"]), dict(json["data"]), json]
        func number(_ container: [String: Any], _ keys: [String]) -> Int? {
            for key in keys {
                if let n = Int(str(container, key)), n >= 0 { return n }
            }
            return nil
        }
        for container in containers {
            for key in ["items", "list", "records", "rows", "data", "result"] {
                let raw = container[key]
                var decoded = raw
                if let text = raw as? String { decoded = try? JSONSerialization.jsonObject(with: Data(text.utf8)) }
                if let items = decoded as? [[String: Any]] {
                    return (items, number(container, ["totalPage", "totalPages", "pages"]) ?? number(json, ["totalPage", "totalPages", "pages"]),
                            number(container, ["totalCount", "total", "count"]) ?? number(json, ["totalCount", "total", "count"]))
                }
            }
        }
        return nil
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


/// 中通官网 WAP 列表及物流轨迹的纯解析层，可在不使用 Keychain 的情况下回归测试。
enum ZTOParcelParser {
    private static func optional(_ s: String) -> String? { s.isEmpty ? nil : s }
    private static func first(_ values: String...) -> String { values.first { !$0.isEmpty } ?? "" }

    static func time(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if let number = Double(raw), number.isFinite {
            let seconds = abs(number) >= 100_000_000_000 ? number / 1000 : number
            guard seconds > 0, seconds < 32_503_680_000 else { return "" }
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
            fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return fmt.string(from: Date(timeIntervalSince1970: seconds))
        }
        return raw
    }

    private static func traceText(_ t: [String: Any]) -> String {
        let full = CarrierJSON.str(t, "traceDescText", "originalDesc")
        if !full.isEmpty { return full }
        let fragments = CarrierJSON.list(t["traceDesc"]).map { CarrierJSON.str($0, "value") }.joined()
        return first(fragments, CarrierJSON.str(t, "traceDesc", "desc", "description", "content", "remark", "simplifiedDescText", "traceTypeDesc"))
    }

    static func nodes(from traces: [[String: Any]]) -> [TraceNode] {
        traces.compactMap { t -> TraceNode? in
            let text = traceText(t)
            guard !text.isEmpty else { return nil }
            return TraceNode(time: time(CarrierJSON.str(t, "traceTime", "time", "scanTime")), text: text)
        }.sorted { $0.time > $1.time }
    }

    static func parse(_ item: [String: Any], sent: Bool) -> ParcelItem? {
        let mailNo = CarrierJSON.str(item, "billCode", "waybillCode", "mailNo", "billNo")
        guard !mailNo.isEmpty else { return nil }
        let latest = CarrierJSON.dict(item["latestTrace"])
        let pick = CarrierJSON.dict(item["pickAgent"])
        let channel = CarrierJSON.dict(item["orderChannel"])
        let traceCode = CarrierJSON.str(latest, "traceTypeCode", "traceScanType").uppercased()
        let orderCode = CarrierJSON.str(item, "orderBillStatus").uppercased()
        let scene = CarrierJSON.str(latest, "traceSceneCode").uppercased()
        var status = first(CarrierJSON.str(latest, "traceTypeDesc"), CarrierJSON.str(item, "billStatusDesc", "statusDesc", "status"))
        var statusCode = first(orderCode, traceCode)
        let negative = ["未签收", "待签收", "拒签", "拒收", "拒绝签收", "签收失败", "签收异常", "签收中", "未妥投"]
        let signed = !negative.contains(where: { status.contains($0) }) &&
            (["SIGNED", "SIGN", "DELIVERED"].contains(orderCode) ||
             ["SIGNED", "SIGN", "DELIVERED", "6"].contains(traceCode) ||
             scene == "SIGNED_PICKUP" || status == "签收" || status.contains("已签收") ||
             status.contains("本人签收") || status.contains("代签收") || status.contains("已取件") ||
             status.contains("签收成功") || status.contains("妥投"))
        if signed {
            status = "已签收"
            statusCode = "SIGNED"
        } else if traceCode == "5" || status.contains("待取") || status.contains("到站") || status.contains("已入库") {
            status = "待取件"
            statusCode = "ARRIVED"
        }
        let latestTime = time(first(CarrierJSON.str(latest, "traceTime", "time"), CarrierJSON.str(item, "scanTime", "formattedScanTime", "updateDate")))
        let stationPhone = CarrierJSON.list(latest["traceDesc"]).first {
            CarrierJSON.str($0, "type") == "AGENT_PHONE"
        }.map { CarrierJSON.str($0, "value") } ?? ""
        let pickup = CarrierJSON.cleanPickupCode(CarrierJSON.str(pick, "pickCode"))
        var parcel = ParcelItem(
            mailNo: mailNo, company: "中通快递", status: status,
            title: CarrierJSON.str(item, "goodsName", "itemName", "title"),
            station: first(CarrierJSON.str(pick, "agentName"), CarrierJSON.str(latest, "traceAgentPointName")),
            pickupCode: signed ? "" : pickup, statusCode: statusCode,
            receiver: CarrierJSON.str(item, "receiveName", "receiverName"),
            latest: first(traceText(latest), CarrierJSON.str(item, "describe")),
            time: latestTime, signedDate: signed ? latestTime : "",
            sourceDesc: "中通",
            route: [CarrierJSON.str(item, "senderCity", "sendCity", "sendCityName"),
                    CarrierJSON.str(item, "receiveCity", "receiverCity", "receiveCityName")].filter { !$0.isEmpty }.joined(separator: " → "),
            consignDate: time(CarrierJSON.str(item, "sendTime")),
            stationPhone: first(CarrierJSON.str(pick, "agentPhone"), stationPhone),
            postmanMobile: CarrierJSON.str(latest, "traceCourierPhone")
        )
        parcel.carrierSource = "中通"
        parcel.carrierCode = "ZTO"
        parcel.isSentParcel = sent
        parcel.sourceIcon = sent ? "SEND" : "RECEIVE"
        parcel.senderName = optional(CarrierJSON.str(item, "senderName", "sendName"))
        parcel.courierName = optional(CarrierJSON.str(latest, "traceCourierName"))
        parcel.orderCreatedAt = optional(time(CarrierJSON.str(item, "orderCreateTime", "createTime")))
        parcel.receiverPhone = optional(CarrierJSON.str(item, "receiveMobile", "receivePhone", "receiverMobile"))
        parcel.stationAddress = optional(CarrierJSON.str(pick, "agentAddress"))
        let channelCode = CarrierJSON.str(channel, "code").uppercased()
        parcel.sourceCode = optional(channelCode)
        if channelCode == "PDD" || CarrierJSON.str(item, "partnerId") == "PDD_WAY_BILL" {
            parcel.sourceCode = "PDD"
            parcel.sourceDesc = "拼多多"
        } else if let name = optional(CarrierJSON.str(channel, "name")) {
            parcel.sourceDesc = name
        }
        if sent {
            if parcel.sourceCode == nil { parcel.sourceCode = "GENERAL_SENDER" }
        } else {
            let role = CarrierJSON.dict(item["orderRole"])
            let flag = first(CarrierJSON.str(item, "isReceiver"), CarrierJSON.str(role, "isReceiver")).lowercased()
            let tag = CarrierJSON.str(item, "contactTag")
            parcel.bindingRemark = optional(tag)
            if flag == "0" || flag == "false" {
                parcel.isFriend = true
                parcel.receiverRelation = "1"
            } else if flag == "1" || flag == "true" {
                parcel.receiverRelation = "0"
            } else if !tag.isEmpty {
                parcel.isFriend = true
                parcel.receiverRelation = "1"
            }
        }
        if parcel.isSigned { parcel.pickupCode = ""; parcel.codeHidden = false }
        return parcel
    }
}

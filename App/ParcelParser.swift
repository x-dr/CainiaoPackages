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
        if let b = value as? Bool { return b }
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

    static func imageURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("https://") { return trimmed }
        if trimmed.hasPrefix("http://") { return "https://" + String(trimmed.dropFirst(7)) }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("i") { return "https://img.alicdn.com/imgextra/" + trimmed }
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
            } else if let b = dict[key] as? Bool {
                return b ? "true" : "false"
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

    /// 在嵌套结构里找第一个非空字符串字段（token 等字段位置不确定时用，跳过布尔值）。
    static func findString(_ value: Any, keys: [String], depth: Int = 0) -> String {
        guard depth < 6, !keys.isEmpty else { return "" }
        if let dict = value as? [String: Any] {
            for key in keys {
                if dict[key] is Bool { continue }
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

    private static func isNonEmptyValue(_ value: Any) -> Bool {
        if value is NSNull { return false }
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed.lowercased() != "null" && trimmed != "[]" && trimmed != "{}"
        }
        if let arr = value as? [Any] { return !arr.isEmpty }
        if let dict = value as? [String: Any] { return !dict.isEmpty }
        return true
    }

    private static func unwrapJSONContainer(_ value: Any) -> Any {
        guard let s = value as? String else { return value }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return value
        }
        return obj
    }

    /// 在嵌套 JSON 对象中查找包含指定键的字典（优先返回非空值，支持深层楼层与内嵌 JSON 字符串）。
    static func holder(_ value: Any?, key: String, depth: Int = 16) -> [String: Any]? {
        var fallback: [String: Any]? = nil
        func search(_ current: Any?, remaining: Int) -> [String: Any]? {
            guard remaining > 0, let current else { return nil }
            let node = unwrapJSONContainer(current)
            if let dict = node as? [String: Any] {
                if let v = dict[key], !(v is NSNull) {
                    if isNonEmptyValue(v) { return dict }
                    if fallback == nil { fallback = dict }
                }
                for k in dict.keys.sorted() {
                    if let found = search(dict[k], remaining: remaining - 1) { return found }
                }
            } else if let array = node as? [Any] {
                for child in array {
                    if let found = search(child, remaining: remaining - 1) { return found }
                }
            }
            return nil
        }
        return search(value, remaining: depth) ?? fallback
    }

    /// 在嵌套 JSON 对象中收集所有包含指定非空键的字典（用于多楼层/多包裹物流响应）。
    static func allHolders(_ value: Any?, key: String, depth: Int = 16) -> [[String: Any]] {
        var results: [[String: Any]] = []
        func walk(_ current: Any?, remaining: Int) {
            guard remaining > 0, let current else { return }
            let node = unwrapJSONContainer(current)
            if let dict = node as? [String: Any] {
                if let v = dict[key], !(v is NSNull) {
                    results.append(dict)
                }
                for k in dict.keys.sorted() {
                    walk(dict[k], remaining: remaining - 1)
                }
            } else if let array = node as? [Any] {
                for child in array {
                    walk(child, remaining: remaining - 1)
                }
            }
        }
        walk(value, remaining: depth)
        return results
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


/// 线程安全复用的北京时间格式化与多格式时间解析器。
enum ShanghaiTimestamp {
    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt
    }()
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }()
    private static let fullDateRegex = try! NSRegularExpression(pattern: #"(?:(20\d\d)\s*[-/.年]\s*)?(\d{1,2})\s*[-/.月]\s*(\d{1,2})"#)
    private static let clockRegex = try! NSRegularExpression(pattern: #"(\d{1,2}):(\d\d)(?::(\d\d))?"#)

    static func format(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return formatter.string(from: date)
    }

    static func parseEpochOrString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let number = Double(trimmed), number.isFinite {
            let seconds = abs(number) >= 100_000_000_000 ? number / 1000 : number
            guard seconds > 0, seconds < 32_503_680_000 else { return "" }
            return format(Date(timeIntervalSince1970: seconds))
        }
        return trimmed
    }

    /// 兼容毫秒/秒时间戳、YYYY-MM-DD HH:mm:ss、MM-DD HH:mm、今天/昨天/前天。
    static func normalize(_ raw: String, now: Date = Date()) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.allSatisfy({ $0.isASCII && $0.isNumber }), (10...13).contains(trimmed.count) {
            return parseEpochOrString(trimmed)
        }
        let ns = trimmed as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let clockMatch = clockRegex.firstMatch(in: trimmed, range: fullRange)
        let hour = clockMatch.flatMap { Int(ns.substring(with: $0.range(at: 1))) } ?? 0
        let minute = clockMatch.flatMap { Int(ns.substring(with: $0.range(at: 2))) } ?? 0
        let second: Int = {
            guard let m = clockMatch, m.range(at: 3).location != NSNotFound else { return 0 }
            return Int(ns.substring(with: m.range(at: 3))) ?? 0
        }()
        if let dayMatch = fullDateRegex.firstMatch(in: trimmed, range: fullRange) {
            let hasYear = dayMatch.range(at: 1).location != NSNotFound
            let nowYear = calendar.component(.year, from: now)
            let year = hasYear ? (Int(ns.substring(with: dayMatch.range(at: 1))) ?? nowYear) : nowYear
            let month = Int(ns.substring(with: dayMatch.range(at: 2))) ?? 1
            let day = Int(ns.substring(with: dayMatch.range(at: 3))) ?? 1
            var comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
            if !hasYear, let candidate = calendar.date(from: comps), candidate > now {
                comps.year = year - 1
            }
            if let date = calendar.date(from: comps) {
                return format(date)
            }
        }
        let relativeDays = ["今天": 0, "昨天": -1, "前天": -2]
        for (word, offset) in relativeDays where trimmed.contains(word) {
            if let base = calendar.date(byAdding: .day, value: offset, to: now) {
                var comps = calendar.dateComponents([.year, .month, .day], from: base)
                comps.hour = hour; comps.minute = minute; comps.second = second
                if let date = calendar.date(from: comps) {
                    return format(date)
                }
            }
        }
        return ""
    }
}

/// 从物流描述中提取取件码、驿站名、电话和预计送达时间。
enum PickupTextExtractor {
    private static let codeNamed = try! NSRegularExpression(
        pattern: #"(?:取件码|提货码|取货码|自提码|取件密码|开箱码)(?:为|是)?[:：\s【\[（(]*([A-Za-z0-9-]{3,16})(?![A-Za-z0-9-])"#
    )
    private static let codeVoucher = try! NSRegularExpression(
        pattern: #"凭[:：\s【\[（(]*([A-Za-z0-9-]{4,14})[】\]）)\s]*(?:至|到|前往|取件|领取)"#
    )
    private static let stationRegex = try! NSRegularExpression(
        pattern: #"【([^】]{2,40}?(?:驿站|自提点|代收点|快递柜|自提柜|丰巢|门卫|超市)[^】]{0,20})】"#
    )
    private static let mobileRegex = try! NSRegularExpression(pattern: #"(?<!\d)(1[3-9]\d{9})(?!\d)"#)
    private static let etaRegex = try! NSRegularExpression(pattern: #"预计[^，。；,;]{1,24}?(?:送达|送到|到达)"#)
    private static let htmlTagRegex = try! NSRegularExpression(pattern: #"<[^>]+>"#)

    private static func firstCapture(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String {
        guard !text.isEmpty else { return "" }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              group < m.numberOfRanges, m.range(at: group).location != NSNotFound else { return "" }
        return ns.substring(with: m.range(at: group)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func pickupCode(in text: String) -> String {
        let named = firstCapture(codeNamed, in: text)
        if !named.isEmpty { return named }
        return firstCapture(codeVoucher, in: text)
    }

    static func station(in text: String) -> String {
        firstCapture(stationRegex, in: text)
    }

    static func phone(in text: String) -> String {
        firstCapture(mobileRegex, in: text)
    }

    static func eta(in text: String) -> String {
        firstCapture(etaRegex, in: text, group: 0)
    }

    static func stripHTML(_ text: String) -> String {
        let ns = text as NSString
        return htmlTagRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isWaitingAtStation(_ text: String) -> Bool {
        let keywords = ["待取", "待自提", "待提货", "暂存", "已投递", "已放入", "已存放", "已入库", "已到驿站", "凭取件码", "取件码"]
        return keywords.contains(where: { text.contains($0) }) || !pickupCode(in: text).isEmpty
    }
}

/// 从 H5 页面 HTML 中提取内嵌 JSON 对象（如 window.rawData = {...} / __NEXT_DATA__）。
enum HTMLJSONExtractor {
    static func extract(from html: String, markerPattern: String) -> [String: Any]? {
        guard let regex = try? NSRegularExpression(pattern: markerPattern) else { return nil }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let afterEnd = match.range.location + match.range.length
        guard afterEnd < ns.length else { return nil }
        let tail = ns.substring(from: afterEnd)
        guard let openIdx = tail.firstIndex(of: "{") else { return nil }
        let prefix = String(tail[..<openIdx])
        if prefix.contains("null") || prefix.contains(";") { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var endIdx: String.Index?
        var idx = openIdx
        while idx < tail.endIndex {
            let ch = tail[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 { endIdx = idx; break }
                }
            }
            idx = tail.index(after: idx)
        }
        guard let endIdx else { return nil }
        let slice = String(tail[openIdx...endIdx])
        return (try? JSONSerialization.jsonObject(with: Data(slice.utf8))) as? [String: Any]
    }
}

/// 解析 X.509 SubjectPublicKeyInfo / PKCS#1 RSA 公钥，供 SecKeyCreateWithData 使用。
enum ASN1RSAKey {
    private static func readTLV(_ bytes: [UInt8], at offset: Int, limit: Int) -> (tag: UInt8, contentStart: Int, contentEnd: Int)? {
        guard offset + 2 <= limit else { return nil }
        let tag = bytes[offset]
        let firstLen = bytes[offset + 1]
        var cursor = offset + 2
        let length: Int
        if firstLen < 0x80 {
            length = Int(firstLen)
        } else {
            let count = Int(firstLen & 0x7F)
            guard count > 0, count <= 4, cursor + count <= limit else { return nil }
            var acc = 0
            for _ in 0..<count {
                acc = (acc << 8) | Int(bytes[cursor])
                cursor += 1
            }
            length = acc
        }
        guard cursor + length <= limit else { return nil }
        return (tag, cursor, cursor + length)
    }

    /// 输入 PEM 或纯 Base64 DER 公钥，输出可直接传给 SecKeyCreateWithData 的 PKCS#1 RSAPublicKey DER。
    static func pkcs1PublicKeyData(fromPEMOrBase64 raw: String) -> Data? {
        let cleaned = raw.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("-----") }
            .joined()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let der = Data(base64Encoded: cleaned) else { return nil }
        let bytes = [UInt8](der)
        guard let outer = readTLV(bytes, at: 0, limit: bytes.count), outer.tag == 0x30 else { return nil }
        guard let first = readTLV(bytes, at: outer.contentStart, limit: outer.contentEnd) else { return nil }
        // 已经是 PKCS#1 SEQUENCE { INTEGER modulus, INTEGER exponent }
        if first.tag == 0x02 { return der }
        // X.509 SubjectPublicKeyInfo: SEQUENCE { SEQUENCE (AlgorithmIdentifier), BIT STRING (0x00 || PKCS#1) }
        guard first.tag == 0x30,
              let bitString = readTLV(bytes, at: first.contentEnd, limit: outer.contentEnd),
              bitString.tag == 0x03,
              bitString.contentEnd > bitString.contentStart + 1,
              bytes[bitString.contentStart] == 0x00 else { return nil }
        let innerStart = bitString.contentStart + 1
        guard bytes[innerStart] == 0x30 else { return nil }
        return Data(bytes[innerStart..<bitString.contentEnd])
    }
}

/// 严格 RFC 3986 Query / Form 编码（包含 + / = 等字符，避免 Base64 签名被服务端转成空格）。
enum StrictPercentEncoding {
    private static let allowed: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return set
    }()

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func queryString(_ items: [(String, String)]) -> String {
        items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}


/// 中通官网 WAP 列表及物流轨迹的纯解析层，可在不使用 Keychain 的情况下回归测试。
enum ZTOParcelParser {
    private static func optional(_ s: String) -> String? { s.isEmpty ? nil : s }
    private static func first(_ values: String...) -> String { values.first { !$0.isEmpty } ?? "" }

    static func time(_ raw: String) -> String {
        ShanghaiTimestamp.parseEpochOrString(raw)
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


/// 圆通官网列表纯解析层（抽离以支持无 Keychain 回归测试，修复否定签收误判与收件分类缺失）。
enum YTOParcelParser {
    private static let negativeSigned = [
        "未签收", "待签收", "拒签", "拒收", "拒绝签收", "签收失败",
        "签收异常", "签收中", "未妥投", "未取件", "待取件", "待确认签收"
    ]

    static func parse(_ item: [String: Any], sent: Bool) -> ParcelItem? {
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
            let hasNegative = negativeSigned.contains(where: { status.contains($0) })
            if !hasNegative && (status == "签收" || status.contains("已签收")
                || status.contains("本人签收") || status.contains("代签收")
                || status.contains("签收成功") || status.contains("已取件") || status.contains("妥投")) {
                statusCode = "SIGN"
            }
        }
        if status.isEmpty { status = "运输中" }
        let senderCity = CarrierJSON.str(item, "senderCityName", "senderCity")
        let receiverCity = CarrierJSON.str(item, "receiverCityName", "receiverCity")
        let latestTime = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(track, "opTime", "time"))
        let latestDesc = CarrierJSON.str(track, "description", "desc")
        var parcel = ParcelItem(
            mailNo: mailNo,
            company: "圆通速递",
            status: status,
            title: CarrierJSON.str(item, "goodsName", "itemName", "title"),
            station: CarrierJSON.str(item, "stationName"),
            pickupCode: "",
            statusCode: statusCode,
            receiver: CarrierJSON.str(item, "receiverName"),
            latest: latestDesc,
            time: latestTime,
            route: [senderCity, receiverCity].filter { !$0.isEmpty }.joined(separator: " → "),
            consignDate: ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "canvassTime"))
        )
        parcel.sourceDesc = "圆通"
        parcel.carrierSource = "圆通"
        parcel.carrierCode = "YTO"
        parcel.isSentParcel = sent
        parcel.sourceIcon = sent ? "SEND" : "RECEIVE"
        parcel.sourceCode = sent ? "GENERAL_SENDER" : "GENERAL_RECEIVER"
        let created = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "orderCreateTime", "createTime"))
        if !created.isEmpty { parcel.orderCreatedAt = created }
        if parcel.isSigned {
            parcel.signedDate = latestTime
            parcel.pickupCode = ""
            parcel.codeHidden = false
        } else if parcel.isArrived {
            if parcel.pickupCode.isEmpty { parcel.pickupCode = PickupTextExtractor.pickupCode(in: latestDesc) }
            if parcel.station.isEmpty { parcel.station = PickupTextExtractor.station(in: latestDesc) }
        }
        return parcel
    }
}


/// 顺丰官网 `waybill/{no}/detail` 返回的运单详情。
struct SFWaybillDetail: Equatable, Sendable {
    var consignedAt: String = ""
    var route: String = ""
    var consignorAddress: String = ""
    var addresseeAddress: String = ""
    var pickupAddress: String = ""
    var feeSummary: String = ""
    var deliverEmpCode: String = ""
    var consigneeEmpCode: String = ""
    var courierName: String = ""
    var courierPhone: String = ""

    var isEmpty: Bool {
        consignedAt.isEmpty && route.isEmpty && consignorAddress.isEmpty
            && addresseeAddress.isEmpty && pickupAddress.isEmpty
            && feeSummary.isEmpty && courierName.isEmpty && courierPhone.isEmpty
    }
}

/// 顺丰官网「运单查询」纯解析层（参考 MaYIHEI/patch sf.ts）。
enum SFParcelParser {
    private static let statusMap: [String: (desc: String, code: String)] = [
        "2": ("运送中", "TRANSPORT"),
        "3": ("派送中", "DELIVERING"),
        "4": ("已签收", "SIGNED"),
        "8": ("已退回", "SIGNED"),
        "9": ("已转寄", "TRANSPORT"),
        "10": ("已取件", "SIGNED"),
        "11": ("待取件", "ARRIVED"),
        "12": ("异常", "EXCEPTION"),
        "13": ("待派送", "TRANSPORT")
    ]
    static let logoURL = "https://img.alicdn.com/imgextra/i4/6000000002393/O1CN011TY2QUOdnU7UPBc_!!6000000002393-2-urc.png"

    private static func currencyPrefix(_ code: String) -> String {
        switch code.uppercased() {
        case "", "CNY", "RMB": return "¥"
        case "HKD": return "HK$"
        case "TWD": return "NT$"
        case "MOP": return "MOP$"
        case "USD": return "$"
        default: return code.uppercased() + " "
        }
    }

    private static func formatFeeAmount(_ amount: Double) -> String {
        let rounded = (amount * 100).rounded() / 100
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", rounded)
        }
        if (rounded * 10).truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.1f", rounded)
        }
        return String(format: "%.2f", rounded)
    }

    static func parseDetail(_ dict: [String: Any]) -> SFWaybillDetail {
        let sourceCity = CarrierJSON.str(dict, "sourceCityName", "originOld", "origin")
        let destCity = CarrierJSON.str(dict, "destCityName", "destinationOld", "destination")
        let route = [sourceCity, destCity].filter { !$0.isEmpty }.joined(separator: " → ")
        let hideFeeFlag = CarrierJSON.str(dict, "isHideFee").lowercased()
        let hideFee = hideFeeFlag == "true" || hideFeeFlag == "1"
        var feeParts: [String] = []
        if !hideFee {
            for fee in CarrierJSON.list(dict["waybillFees"]) {
                let rawAmt = (fee["feeAmt"] as? NSNumber)?.doubleValue
                    ?? Double(CarrierJSON.str(fee, "feeAmt"))
                guard let amt = rawAmt, amt.isFinite, amt > 0 else { continue }
                let rawName = CarrierJSON.str(fee, "feeName")
                let name = rawName.isEmpty ? (CarrierJSON.str(fee, "feeCode") == "1" ? "运费" : "费用") : rawName
                let prefix = currencyPrefix(CarrierJSON.str(fee, "currencyCode"))
                feeParts.append("\(name) \(prefix)\(formatFeeAmount(amt))")
            }
        }
        return SFWaybillDetail(
            consignedAt: ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(dict, "consignedTm", "consignTime")),
            route: route,
            consignorAddress: CarrierJSON.str(dict, "consignorAddr"),
            addresseeAddress: CarrierJSON.str(dict, "addresseeAddr"),
            pickupAddress: CarrierJSON.str(dict, "pickupAddr"),
            feeSummary: feeParts.joined(separator: " · "),
            deliverEmpCode: CarrierJSON.str(dict, "deliverEmpCode"),
            consigneeEmpCode: CarrierJSON.str(dict, "consigneeEmpCode")
        )
    }

    static func nodes(from routes: [[String: Any]]) -> [TraceNode] {
        routes.compactMap { item -> TraceNode? in
            let text = PickupTextExtractor.stripHTML(CarrierJSON.str(item, "remark"))
            guard !text.isEmpty else { return nil }
            let t = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "scanDateTime"))
            return TraceNode(time: t, text: text)
        }.sorted { $0.time > $1.time }
    }

    static func parse(_ item: [String: Any], nodes: [TraceNode] = []) -> ParcelItem? {
        let mailNo = CarrierJSON.str(item, "waybillno").uppercased()
        let rawStatus = CarrierJSON.str(item, "waybillStatus")
        guard !mailNo.isEmpty, let mapped = statusMap[rawStatus] else { return nil }
        let lastText = nodes.first?.text ?? ""
        let lastTime = nodes.first?.time ?? ""
        let origin = CarrierJSON.str(item, "originOld", "origin")
        let dest = CarrierJSON.str(item, "destinationOld", "destination")
        let route = [origin, dest].filter { !$0.isEmpty }.joined(separator: " → ")
        let etaRaw = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "expectedDeliveryTime", "pisDeliveryTm"))
        let endTime = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "endTime"))
        let signed = mapped.code == "SIGNED"
        let arrived = !signed && (mapped.code == "ARRIVED" || PickupTextExtractor.isWaitingAtStation(lastText))
        let finalStatus = arrived ? "待取件" : mapped.desc
        let finalCode = signed ? "SIGNED" : (arrived ? "ARRIVED" : mapped.code)
        var parcel = ParcelItem(
            mailNo: mailNo,
            company: "顺丰速运",
            status: finalStatus,
            title: "顺丰 尾号 " + String(mailNo.suffix(4)),
            station: arrived ? PickupTextExtractor.station(in: lastText) : "",
            pickupCode: arrived ? PickupTextExtractor.pickupCode(in: lastText) : "",
            statusCode: finalCode,
            latest: lastText,
            time: signed ? (endTime.isEmpty ? lastTime : endTime) : lastTime,
            signedDate: signed ? (endTime.isEmpty ? lastTime : endTime) : "",
            logoURL: logoURL,
            sourceDesc: "顺丰",
            route: route,
            eta: (!signed && !arrived) ? etaRaw : "",
            postmanMobile: PickupTextExtractor.phone(in: lastText)
        )
        parcel.carrierCode = "SF"
        parcel.carrierSource = "顺丰"
        parcel.isSentParcel = false
        parcel.sourceIcon = "RECEIVE"
        parcel.sourceCode = "GENERAL_RECEIVER"
        return parcel
    }
}


/// 丰巢待取柜件纯解析层（参考 MaYIHEI/patch fengchao.ts）。
enum FCParcelParser {
    private static let waybillRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9]{8,30}$"#)

    static func parseCabinets(_ cabinets: [[String: Any]]) -> [ParcelItem] {
        var out: [ParcelItem] = []
        for cabinet in cabinets {
            let rawAddress = CarrierJSON.str(cabinet, "address")
            let stationName: String
            if rawAddress.isEmpty {
                stationName = "丰巢快递柜"
            } else if rawAddress.contains("丰巢") {
                stationName = rawAddress
            } else {
                stationName = "丰巢 " + rawAddress
            }
            for box in CarrierJSON.list(cabinet["boxes"]) {
                let spot = CarrierJSON.str(box, "location")
                for pkg in CarrierJSON.list(box["packages"]) {
                    let expressId = CarrierJSON.str(pkg, "expressId")
                    let code = CarrierJSON.cleanPickupCode(CarrierJSON.str(pkg, "code"))
                    let isMailNo = !expressId.isEmpty && waybillRegex.firstMatch(
                        in: expressId, range: NSRange(location: 0, length: (expressId as NSString).length)
                    ) != nil
                    let mailNo = isMailNo ? expressId.uppercased() : ""
                    let orderKey = expressId.isEmpty ? code : expressId
                    guard !mailNo.isEmpty || !orderKey.isEmpty else { continue }
                    let company = CarrierJSON.str(pkg, "companyName")
                    let displayCompany = company.isEmpty ? "丰巢快递" : company
                    let statusDesc = CarrierJSON.str(pkg, "pickStatusDesc")
                    let sendTm = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(pkg, "sendTm"))
                    var parcel = ParcelItem(
                        mailNo: mailNo,
                        company: displayCompany,
                        status: statusDesc.isEmpty ? "待取件" : statusDesc,
                        title: displayCompany + "的包裹",
                        station: stationName,
                        pickupCode: code,
                        statusCode: "ARRIVED",
                        time: sendTm,
                        logoURL: ParcelParser.imageURL(CarrierJSON.str(pkg, "companyLogoUrl")),
                        sourceDesc: "丰巢",
                        postmanMobile: CarrierJSON.str(pkg, "staffMobile")
                    )
                    parcel.carrierSource = "丰巢"
                    parcel.isSentParcel = false
                    parcel.sourceIcon = "RECEIVE"
                    parcel.sourceCode = "GENERAL_RECEIVER"
                    parcel.orderId = "fc:" + orderKey
                    if !rawAddress.isEmpty { parcel.stationAddress = rawAddress }
                    if !spot.isEmpty { parcel.boxSpot = spot }
                    let mobile = CarrierJSON.str(pkg, "clientMobile")
                    if !mobile.isEmpty { parcel.receiverPhone = mobile }
                    out.append(parcel)
                }
            }
        }
        return out
    }
}


/// 京东快递与京东商城订单纯解析层（参考 MaYIHEI/patch jdexpress.ts & shops.ts）。
enum JDParcelParser {
    static let logoURL = "https://img.alicdn.com/imgextra/i4/6000000001570/O1CN011NT6Spx0YnDsG2P_!!6000000001570-2-urc.png"
    private static let expressStatusMap: [String: (desc: String, code: String)] = [
        "1": ("待揽件", "WAIT_CONSIGN"),
        "2": ("运输中", "TRANSPORT"),
        "3": ("派送中", "DELIVERING"),
        "4": ("已签收", "SIGNED"),
        "5": ("已拒收", "SIGNED"),
        "7": ("异常", "EXCEPTION"),
        "8": ("已揽件", "GOT"),
        "9": ("待自提", "ARRIVED")
    ]
    private static let skipOrderWords = ["取消", "关闭", "退款", "售后", "待付款", "等待付款", "未支付", "待分享", "待成团", "拼团中", "待使用"]
    private static let negativeOrderWords = [
        "未完成", "待完成", "部分完成", "未签收", "待签收", "拒签", "拒收", "拒绝签收",
        "签收失败", "签收异常", "签收中", "未妥投", "未送达", "未取", "待取", "待自提",
        "待收货", "等待收货", "待发货", "待出库"
    ]
    private static let doneOrderWords = [
        "已完成", "订单完成", "交易完成", "服务完成", "配送完成", "签收", "已取",
        "交易成功", "待评价", "已评价", "已收货", "已送达", "妥投"
    ]
    private static let waybillRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9]{8,30}$"#)

    private static func isWaybill(_ s: String) -> Bool {
        !s.isEmpty && waybillRegex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func normalizeWaybill(_ raw: String, excludingOrderId: String = "") -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !value.isEmpty else { return "" }
        // 京东多件子母单常带 "-1-1-" 后缀，截断为标准主运单号以便合并与查轨迹。
        if value.hasPrefix("JD"), let dash = value.firstIndex(of: "-") {
            value = String(value[..<dash])
        }
        guard isWaybill(value) else { return "" }
        let excluded = excludingOrderId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !excluded.isEmpty && value == excluded { return "" }
        return value
    }

    static func isOrderCompleted(_ rawStatus: String) -> Bool {
        let status = rawStatus.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !status.isEmpty else { return false }
        if negativeOrderWords.contains(where: { status.contains($0) }) { return false }
        return status == "完成" || status == "送达"
            || doneOrderWords.contains(where: { status.contains($0) })
    }

    static func isLikelyVirtualOrder(_ parcel: ParcelItem) -> Bool {
        let shop = (parcel.shopName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if ["保障服务", "京东服务", "充值中心", "虚拟商品"].contains(where: { shop.contains($0) }) {
            return true
        }
        return parcel.goodsNum == 0 && (parcel.title.isEmpty || parcel.title == "京东订单")
    }

    static func parseExpress(_ item: [String: Any]) -> ParcelItem? {
        let base = CarrierJSON.dict(item["baseOrderInfo"])
        let cus = CarrierJSON.dict(base["cusBaseInfo"])
        let mailNo = CarrierJSON.str(base, "customOrderNo").uppercased()
        let rawStatus = CarrierJSON.str(cus, "orderStatus")
        guard !mailNo.isEmpty, let mapped = expressStatusMap[rawStatus] else { return nil }
        let ship = CarrierJSON.dict(item["shipmentInfo"])
        let shipExt = CarrierJSON.dict(ship["extendProps"])
        let endStation = CarrierJSON.dict(ship["endStation"])
        let staff = CarrierJSON.dict(endStation["staffInfo"])
        let goods = CarrierJSON.list(item["goodsInfos"]).first ?? [:]
        let cargo = CarrierJSON.list(item["cargoInfos"]).first ?? [:]
        let shot = CarrierJSON.list(item["attachmentInfos"]).first { CarrierJSON.str($0, "attachmentType") == "pickUp" } ?? [:]
        let shotNested = CarrierJSON.list(shot["cusAttachmentInfoDtoList"]).first { CarrierJSON.str($0, "fileFormatType") == "2" }
        let shotURL = (shotNested?["attachmentUrlList"] as? [String])?.first ?? CarrierJSON.str(shot, "attachmentUrl")
        let pic = [CarrierJSON.str(cargo, "imageUrl"), shotURL].map(ParcelParser.imageURL).first { !$0.isEmpty } ?? ""
        let goodsName = CarrierJSON.str(goods, "goodsName")
        let statusName = CarrierJSON.str(cus, "orderStatusName")
        let signed = mapped.code == "SIGNED"
        let arrived = mapped.code == "ARRIVED"
        let eta = (!signed && !arrived)
            ? ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(ship, "planDeliveryTime", "originalPromiseTime"))
            : ""
        let endTime = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(cus, "deliveryEndTime"))
        let fallbackTime = ShanghaiTimestamp.parseEpochOrString(
            CarrierJSON.str(cus, "lastOperateTime", "operateTime", "updateTime", "createTime")
        )
        let createdTime = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(cus, "createTime", "orderCreateTime"))
        // receiveCode 是收件人取件码；pickupCode 是寄件用的，不能混用。
        let pickup = arrived ? CarrierJSON.cleanPickupCode(
            CarrierJSON.str(ship, "receiveCode").isEmpty ? CarrierJSON.str(shipExt, "waitSelfMessage") : CarrierJSON.str(ship, "receiveCode")
        ) : ""
        let consignee = CarrierJSON.dict(item["consigneeInfo"])
        var parcel = ParcelItem(
            mailNo: mailNo,
            company: "京东快递",
            status: statusName.isEmpty ? mapped.desc : statusName,
            title: goodsName.isEmpty ? ("京东快递 尾号 " + String(mailNo.suffix(4))) : goodsName,
            station: arrived ? CarrierJSON.str(endStation, "stationName") : "",
            pickupCode: pickup,
            statusCode: mapped.code,
            imageURL: pic,
            time: signed ? (endTime.isEmpty ? fallbackTime : endTime) : fallbackTime,
            signedDate: signed ? (endTime.isEmpty ? fallbackTime : endTime) : "",
            logoURL: logoURL,
            sourceDesc: "京东",
            eta: eta,
            stationPhone: CarrierJSON.str(endStation, "telephone"),
            postmanMobile: CarrierJSON.str(staff, "staffTelephone")
        )
        parcel.carrierCode = "JD"
        parcel.carrierSource = "京东"
        parcel.sourceCode = "JD"
        parcel.sourceIcon = "RECEIVE"
        parcel.isSentParcel = false
        parcel.orderId = "jd:" + mailNo
        if !createdTime.isEmpty { parcel.orderCreatedAt = createdTime }
        let addr = CarrierJSON.str(CarrierJSON.dict(endStation["addressInfo"]), "address")
        if !addr.isEmpty { parcel.stationAddress = addr }
        let staffName = CarrierJSON.str(staff, "staffName")
        if !staffName.isEmpty { parcel.courierName = staffName }
        let phone = CarrierJSON.str(consignee, "consigneeMobile")
        if !phone.isEmpty { parcel.receiverPhone = phone }
        return parcel
    }

    static func parseExpressNodes(from json: [String: Any]) -> [TraceNode] {
        let data = CarrierJSON.dict(json["data"])
        let groups = CarrierJSON.list(data["waybillTraceDtos"])
        var out: [TraceNode] = []
        for group in groups {
            for item in CarrierJSON.list(group["waybillTraceList"]) {
                if CarrierJSON.str(item, "hideStatus") == "1" { continue }
                let text = CarrierJSON.str(item, "descr")
                guard !text.isEmpty else { continue }
                let t = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "operateTime"))
                out.append(TraceNode(time: t, text: text))
            }
        }
        return out.sorted { $0.time > $1.time }
    }

    static func parseOrder(_ item: [String: Any]) -> ParcelItem? {
        let waybillFloor = CarrierJSON.dict(item["waybillFloor"])
        let bill = CarrierJSON.str(waybillFloor, "waybillNo")
        let orderId = CarrierJSON.str(item, "orderId")
        let id = orderId.isEmpty ? bill : orderId
        let status = [
            CarrierJSON.str(item, "orderStatusShow"),
            CarrierJSON.str(CarrierJSON.dict(item["orderStatusInfo"]), "orderStatusName"),
            CarrierJSON.str(waybillFloor, "status")
        ].first { !$0.isEmpty } ?? ""
        guard !id.isEmpty, !status.isEmpty else { return nil }
        if skipOrderWords.contains(where: { status.contains($0) }) { return nil }
        let orderMsg = CarrierJSON.dict(item["orderMsg"])
        let goods = CarrierJSON.list(orderMsg["wareInfoList"]).isEmpty
            ? CarrierJSON.list(item["wareInfoList"])
            : CarrierJSON.list(orderMsg["wareInfoList"])
        let progress = [
            CarrierJSON.dict(item["trackProgress"]),
            CarrierJSON.list(item["trackProgressList"]).first ?? [:],
            CarrierJSON.dict(item["stepFloor"]),
            CarrierJSON.dict(item["progressInfo"])
        ].first { !$0.isEmpty } ?? [:]
        let promptInfo = CarrierJSON.dict(item["promptInfo"])
        var prompt = CarrierJSON.str(promptInfo, "content")
        if let vars = promptInfo["variableList"] as? [Any] {
            for v in vars {
                if let range = prompt.range(of: "%%%") {
                    let rep = (v as? String) ?? (v as? NSNumber)?.stringValue ?? ""
                    prompt.replaceSubrange(range, with: " \(rep) ")
                }
            }
        }
        prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let latestParts = [
            CarrierJSON.str(progress, "content"),
            [CarrierJSON.str(progress, "messageTitle"), CarrierJSON.str(progress, "title"),
             CarrierJSON.str(progress, "subTitle"), CarrierJSON.str(progress, "message")]
                .filter { !$0.isEmpty }.joined(separator: " "),
            prompt
        ]
        let latest = latestParts.first { !$0.isEmpty } ?? ""
        let combinedText = [latest, prompt].filter { !$0.isEmpty }.joined(separator: " ")
        let candidateNo = [
            bill,
            CarrierJSON.str(waybillFloor, "waybillCode", "waybillNumber", "mailNo", "trackingNo"),
            CarrierJSON.str(progress, "waybillNo", "waybillCode", "waybillNumber", "mailNo", "trackingNo"),
            CarrierJSON.str(orderMsg, "waybillNo", "waybillCode", "waybillNumber", "mailNo", "trackingNo"),
            CarrierJSON.str(item, "waybillNo", "waybillCode", "waybillNumber", "mailNo", "trackingNo")
        ].compactMap { raw -> String? in
            let normalized = normalizeWaybill(raw, excludingOrderId: id)
            return normalized.isEmpty ? nil : normalized
        }.first ?? ""
        let signed = isOrderCompleted(status)
        let arrived = !signed && PickupTextExtractor.isWaitingAtStation(status + " " + combinedText)
        let waitSend = !signed && !arrived && (
            status.contains("待发货") || status.contains("等待出库")
            || status.contains("正在出库") || status.contains("待出库") || status.contains("待揽")
        )
        let statusCode = signed ? "SIGNED" : (arrived ? "ARRIVED" : (status.contains("派送") ? "DELIVERING" : (waitSend ? "WAIT_SEND" : "TRANSPORT")))
        let firstGoods = goods.first ?? [:]
        let rawTitle = CarrierJSON.str(firstGoods, "wname", "wareName", "skuName", "goodsName", "title", "name")
        let baseTitle = rawTitle.isEmpty ? (bill.isEmpty ? "京东订单" : "尾号 " + String(bill.suffix(4))) : rawTitle
        let title = goods.count > 1 ? "\(baseTitle) 等 \(goods.count) 件" : baseTitle
        let pic = ParcelParser.imageURL(CarrierJSON.str(firstGoods, "imageurl", "imageUrl"))
        let shop = CarrierJSON.str(item, "shopName").isEmpty
            ? CarrierJSON.str(CarrierJSON.dict(item["shopInfo"]), "shopName")
            : CarrierJSON.str(item, "shopName")
        let tip = CarrierJSON.str(progress, "tip", "messageTime")
        let tipTime = ShanghaiTimestamp.normalize(tip)
        let ordered = ShanghaiTimestamp.normalize(CarrierJSON.str(item, "dataSubmit"))
        let pickup = arrived ? CarrierJSON.cleanPickupCode(
            CarrierJSON.str(progress, "checkCode").isEmpty ? PickupTextExtractor.pickupCode(in: combinedText) : CarrierJSON.str(progress, "checkCode")
        ) : ""
        var parcel = ParcelItem(
            mailNo: candidateNo,
            company: "京东",
            status: (arrived && !status.contains("待取") && !status.contains("自提")) ? "待取件" : status,
            title: title,
            station: PickupTextExtractor.station(in: combinedText),
            pickupCode: pickup,
            statusCode: statusCode,
            imageURL: pic,
            latest: latest,
            time: tipTime.isEmpty ? ordered : tipTime,
            signedDate: signed ? (tipTime.isEmpty ? ordered : tipTime) : "",
            logoURL: logoURL,
            sourceDesc: "京东",
            eta: (!signed && !arrived) ? PickupTextExtractor.eta(in: combinedText) : "",
            goodsNum: goods.count
        )
        parcel.carrierSource = "京东"
        parcel.sourceCode = "JD"
        parcel.sourceIcon = "RECEIVE"
        parcel.isSentParcel = false
        parcel.orderId = "jd:" + id
        if !shop.isEmpty { parcel.shopName = shop }
        if !ordered.isEmpty { parcel.orderCreatedAt = ordered }
        return parcel
    }

    private static func extractTrackNodes(from rawList: [[String: Any]]) -> [TraceNode] {
        var flat: [TraceNode] = []
        func appendItem(_ item: [String: Any]) {
            var expanded = false
            for subKey in ["orderMessageList", "subMessageList", "messageList", "traceList", "detailList", "childList", "list"] {
                let nested = CarrierJSON.list(item[subKey])
                if !nested.isEmpty {
                    expanded = true
                    for child in nested { appendItem(child) }
                }
            }
            if expanded { return }
            let rawText = CarrierJSON.str(item, "message", "content", "opeRemark", "desc", "description", "trackNodeState", "opeTitle")
            let text = PickupTextExtractor.stripHTML(rawText)
            guard !text.isEmpty, !text.hasPrefix("收货地址："), !text.hasPrefix("收货地址:") else { return }
            let rawTime = CarrierJSON.str(item, "crateTime", "createTime", "opeTime", "operateTime", "msgTime", "time")
            let normalized = ShanghaiTimestamp.normalize(rawTime)
            let t = normalized.isEmpty ? rawTime : normalized
            flat.append(TraceNode(time: t, text: text))
        }
        for item in rawList { appendItem(item) }
        var seen = Set<String>()
        var unique = flat.filter { seen.insert($0.time + "|" + $0.text).inserted }
        let dated = unique.map(\.time).filter { $0.count >= 16 }
        if let first = dated.first, let last = dated.last, first < last {
            unique.reverse()
        }
        return unique
    }

    static func parseOrderTrack(from json: [String: Any], excludingOrderId: String = "")
        -> (mailNo: String, company: String, pickupCode: String, station: String, eta: String, nodes: [TraceNode]) {
        var bestNodes: [TraceNode] = []
        let primaryHolders = CarrierJSON.allHolders(json, key: "orderMessageList")
        for holder in primaryHolders {
            let parsed = extractTrackNodes(from: CarrierJSON.list(holder["orderMessageList"]))
            if parsed.count > bestNodes.count { bestNodes = parsed }
        }
        if bestNodes.isEmpty {
            for fallbackKey in ["orderTrackList", "traceList", "trackList", "progressList", "waybillTraceList"] {
                for holder in CarrierJSON.allHolders(json, key: fallbackKey) {
                    let parsed = extractTrackNodes(from: CarrierJSON.list(holder[fallbackKey]))
                    if parsed.count > bestNodes.count { bestNodes = parsed }
                }
                if !bestNodes.isEmpty { break }
            }
        }
        var mailNo = ""
        var company = ""
        for holder in CarrierJSON.allHolders(json, key: "carrierInfos") {
            for entry in CarrierJSON.list(holder["carrierInfos"]) {
                let candidate = normalizeWaybill(
                    CarrierJSON.str(entry, "waybillNumber", "waybillCode", "waybillNo", "mailNo", "carriageId"),
                    excludingOrderId: excludingOrderId
                )
                if !candidate.isEmpty {
                    mailNo = candidate
                    company = CarrierJSON.str(entry, "carrierName", "companyName", "expressName", "carrierCompany")
                    break
                }
            }
            if !mailNo.isEmpty { break }
        }
        if mailNo.isEmpty {
            for key in ["waybillNumber", "waybillCode", "waybillNo", "carriageId", "deliveryId"] {
                for holder in CarrierJSON.allHolders(json, key: key) {
                    let candidate = normalizeWaybill(CarrierJSON.str(holder, key), excludingOrderId: excludingOrderId)
                    if !candidate.isEmpty {
                        mailNo = candidate
                        if company.isEmpty {
                            company = CarrierJSON.str(holder, "carrierName", "companyName", "expressName", "carrierCompany")
                        }
                        break
                    }
                }
                if !mailNo.isEmpty { break }
            }
        }
        if !mailNo.isEmpty && company.isEmpty && mailNo.hasPrefix("JD") {
            company = "京东快递"
        }
        let spot = CarrierJSON.dict(CarrierJSON.holder(json, key: "virtualNumberInfo")?["virtualNumberInfo"])
        let pickCodeDirect = CarrierJSON.str(CarrierJSON.holder(json, key: "pickCode") ?? [:], "pickCode")
        let vnum = CarrierJSON.str(spot, "virtualNumber")
        let pickupCode = CarrierJSON.cleanPickupCode(pickCodeDirect.isEmpty ? vnum : pickCodeDirect)
        let stationDirect = CarrierJSON.str(CarrierJSON.holder(json, key: "idPickSiteAddress") ?? [:], "idPickSiteAddress")
        let station = stationDirect.isEmpty ? CarrierJSON.str(spot, "stationName") : stationDirect
        let statusFloor = CarrierJSON.dict(CarrierJSON.holder(json, key: "traceStatusFloor")?["traceStatusFloor"])
        let eta = CarrierJSON.str(statusFloor, "promiseTime")
        return (mailNo, company, pickupCode, station, eta.count < 40 ? eta : "", bestNodes)
    }

    /// 零额外请求交叉关联：若京东快递原始报文含商城订单号，或商城订单原始报文含快递单号，直接补全运单号以便自动合并。
    static func linkExpressAndMallOrders(
        expressPairs: [(parcel: ParcelItem, raw: [String: Any])],
        mallPairs: [(parcel: ParcelItem, raw: [String: Any])]
    ) -> [ParcelItem] {
        var mallParcels = mallPairs.map(\.parcel)
        var pendingOrderIndex: [String: Int] = [:]
        for i in mallParcels.indices where mallParcels[i].mailNo.isEmpty {
            if let oid = mallParcels[i].orderId, oid.hasPrefix("jd:") {
                let numeric = String(oid.dropFirst(3))
                if numeric.count >= 8, numeric.allSatisfy(\.isNumber) {
                    pendingOrderIndex[numeric] = i
                }
            }
        }
        func collectTokens(_ value: Any?, into out: inout Set<String>, depth: Int = 10) {
            guard depth > 0, let value else { return }
            if value is Bool { return }
            if let s = value as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if (8...32).contains(trimmed.count) {
                    let upper = trimmed.uppercased()
                    out.insert(upper)
                    if upper.hasPrefix("JD"), let dash = upper.firstIndex(of: "-") {
                        out.insert(String(upper[..<dash]))
                    }
                }
            } else if let n = value as? NSNumber {
                let text = n.stringValue
                if (8...32).contains(text.count) { out.insert(text) }
            } else if let dict = value as? [String: Any] {
                for child in dict.values { collectTokens(child, into: &out, depth: depth - 1) }
            } else if let array = value as? [Any] {
                for child in array { collectTokens(child, into: &out, depth: depth - 1) }
            }
        }
        if !pendingOrderIndex.isEmpty {
            for (exp, raw) in expressPairs where !exp.mailNo.isEmpty {
                var tokens = Set<String>()
                collectTokens(raw, into: &tokens)
                for (orderNo, idx) in pendingOrderIndex where tokens.contains(orderNo) {
                    if mallParcels[idx].mailNo.isEmpty {
                        mallParcels[idx].mailNo = exp.mailNo
                        if mallParcels[idx].company == "京东" { mallParcels[idx].company = exp.company }
                    }
                }
            }
        }
        let expressMailNos = Set(expressPairs.map { $0.parcel.mailNo.uppercased() }.filter { !$0.isEmpty })
        if !expressMailNos.isEmpty {
            for i in mallParcels.indices where mallParcels[i].mailNo.isEmpty {
                var tokens = Set<String>()
                collectTokens(mallPairs[i].raw, into: &tokens)
                if let matched = tokens.first(where: { expressMailNos.contains($0) }) {
                    mallParcels[i].mailNo = matched
                }
            }
        }
        return mallParcels
    }
}


/// 拼多多订单与多多驿站纯解析层（参考 MaYIHEI/patch direct.ts & shops.ts）。
enum PDDParcelParser {
    private static let skipOrderWords = ["取消", "关闭", "退款", "售后", "待付款", "等待付款", "未支付", "待分享", "待成团", "拼团中", "待使用"]

    static func extractOrders(from json: [String: Any]) -> [[String: Any]] {
        guard let holder = CarrierJSON.holder(json, key: "orders") else { return [] }
        let rawList = CarrierJSON.list(holder["orders"])
        var out: [[String: Any]] = []
        for item in rawList {
            if CarrierJSON.str(item, "type") == "2" {
                let nested = CarrierJSON.list(item["orders"])
                if !nested.isEmpty {
                    out.append(contentsOf: nested)
                    continue
                }
            }
            out.append(item)
        }
        return out.filter {
            !CarrierJSON.str($0, "order_sn", "orderSn").isEmpty
                && !CarrierJSON.str($0, "order_status_prompt", "orderStatusPrompt").isEmpty
        }
    }

    static func parseOrder(_ item: [String: Any]) -> ParcelItem? {
        let sn = CarrierJSON.str(item, "order_sn", "orderSn")
        let status = CarrierJSON.str(item, "order_status_prompt", "orderStatusPrompt")
        guard !sn.isEmpty, !status.isEmpty else { return nil }
        if skipOrderWords.contains(where: { status.contains($0) }) { return nil }
        let goods = CarrierJSON.list(item["order_goods"]).isEmpty
            ? CarrierJSON.list(item["orderGoods"])
            : CarrierJSON.list(item["order_goods"])
        let firstGoods = goods.first ?? [:]
        let name = CarrierJSON.str(firstGoods, "goods_name", "goodsName")
        let baseTitle = name.isEmpty ? "拼多多订单" : name
        let title = goods.count > 1 ? "\(baseTitle) 等 \(goods.count) 件" : baseTitle
        let pic = ParcelParser.imageURL(CarrierJSON.str(firstGoods, "thumb_url", "thumbUrl"))
        let mall = CarrierJSON.dict(item["mall"])
        let shop = CarrierJSON.str(mall, "mall_name", "mallName")
        let mailNo = CarrierJSON.str(item, "tracking_number", "trackingNumber").uppercased()
        let signed = JDParcelParser.isOrderCompleted(status)
        let arrived = !signed && PickupTextExtractor.isWaitingAtStation(status)
        let statusCode = signed ? "SIGNED" : (arrived ? "ARRIVED" : (status.contains("待发货") ? "WAIT_SEND" : "TRANSPORT"))
        let ordered = ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "order_time", "orderTime"))
        var parcel = ParcelItem(
            mailNo: mailNo,
            company: "拼多多",
            status: status,
            title: title,
            station: "",
            pickupCode: "",
            statusCode: statusCode,
            imageURL: pic,
            time: ordered,
            signedDate: signed ? ordered : "",
            sourceDesc: "拼多多",
            goodsNum: goods.count
        )
        parcel.carrierSource = "拼多多"
        parcel.sourceCode = "PDD"
        parcel.sourceIcon = "RECEIVE"
        parcel.isSentParcel = false
        parcel.orderId = "pdd:" + sn
        if !shop.isEmpty { parcel.shopName = shop }
        if !ordered.isEmpty { parcel.orderCreatedAt = ordered }
        return parcel
    }

    static func parseStations(from json: [String: Any]) -> [ParcelItem] {
        guard let holder = CarrierJSON.holder(json, key: "combine_list") else { return [] }
        let groups = CarrierJSON.list(holder["combine_list"])
        var out: [ParcelItem] = []
        for group in groups {
            let stationName = CarrierJSON.str(group, "station_name")
            for item in CarrierJSON.list(group["combine_track_list"]) {
                let pickStatus = CarrierJSON.str(item, "pickup_status")
                if pickStatus == "1" || pickStatus == "2" { continue }
                let mailNo = CarrierJSON.str(item, "tracking_number").uppercased()
                let sn = CarrierJSON.str(item, "order_sn")
                guard !mailNo.isEmpty || !sn.isEmpty else { continue }
                let rawCode = CarrierJSON.str(item, "pick_code")
                    .replacingOccurrences(of: "取件码", with: "")
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":：")))
                let code = CarrierJSON.cleanPickupCode(rawCode)
                let shipName = CarrierJSON.str(item, "ship_name")
                let alias = CarrierJSON.str(item, "package_alias_line1")
                var parcel = ParcelItem(
                    mailNo: mailNo,
                    company: shipName.isEmpty ? "拼多多" : shipName,
                    status: "待取件",
                    title: alias.isEmpty ? "驿站的包裹" : alias,
                    station: stationName,
                    pickupCode: code,
                    statusCode: "ARRIVED",
                    imageURL: ParcelParser.imageURL(CarrierJSON.str(item, "pic_url")),
                    sourceDesc: "拼多多"
                )
                parcel.carrierSource = "拼多多"
                parcel.sourceCode = "PDD"
                parcel.sourceIcon = "RECEIVE"
                parcel.isSentParcel = false
                if !sn.isEmpty { parcel.orderId = "pdd:" + sn }
                out.append(parcel)
            }
        }
        return out
    }

    static func parseExpressPage(from json: [String: Any])
        -> (mailNo: String, company: String, courierName: String, courierPhone: String, eta: String, pickupCode: String, nodes: [TraceNode]) {
        let shipping = CarrierJSON.dict(CarrierJSON.holder(json, key: "shipping")?["shipping"])
        let mailNo = CarrierJSON.str(shipping, "trackingNumber", "tracking_number").uppercased()
        let company = CarrierJSON.str(shipping, "shippingName", "shipping_name")
        let traces = CarrierJSON.list(shipping["traces"])
        let nodes = traces.compactMap { item -> TraceNode? in
            let text = CarrierJSON.str(item, "info", "desc")
            guard !text.isEmpty else { return nil }
            let rawTime = CarrierJSON.str(item, "time")
            let t = rawTime.isEmpty
                ? ShanghaiTimestamp.parseEpochOrString(CarrierJSON.str(item, "timestamp"))
                : rawTime
            return TraceNode(time: t, text: text)
        }.sorted { $0.time > $1.time }
        let postman = CarrierJSON.dict(
            CarrierJSON.holder(json, key: "postmanInfo")?["postmanInfo"]
                ?? CarrierJSON.holder(json, key: "postman_info")?["postman_info"]
        )
        let forecast = CarrierJSON.dict(
            CarrierJSON.holder(json, key: "timeForecast")?["timeForecast"]
                ?? CarrierJSON.holder(json, key: "time_forecast")?["time_forecast"]
        )
        let cabinet = CarrierJSON.dict(CarrierJSON.holder(json, key: "cabinetData")?["cabinetData"])
        let eta = CarrierJSON.str(forecast, "timeForecastDesc", "time_forecast_desc")
        return (
            mailNo,
            company,
            CarrierJSON.str(postman, "name"),
            CarrierJSON.str(postman, "phone"),
            eta.count < 40 ? eta : "",
            CarrierJSON.cleanPickupCode(CarrierJSON.str(cabinet, "code")),
            nodes
        )
    }
}


/// 小米商城与华为商城纯解析层（参考 MaYIHEI/patch stores.ts）。
enum StoreParcelParser {
    private static let skipWords = ["取消", "关闭", "退款", "售后", "待付", "待支付", "未支付", "处理中", "待处理", "已提交", "审核", "定金", "订金", "尾款", "预约", "自提", "取货"]
    private static let waybillRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9]{8,30}$"#)
    private static let hwStatusMap: [String: String] = [
        "4": "正在出库", "5": "等待发货", "501": "部分出库",
        "6": "待收货", "601": "部分发货", "7": "已完成"
    ]

    private static func isWaybill(_ s: String) -> Bool {
        !s.isEmpty && waybillRegex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func parseMiOrder(_ item: [String: Any]) -> ParcelItem? {
        let pickupInfo = CarrierJSON.dict(item["pickup_info"])
        let isPickup = CarrierJSON.str(pickupInfo, "is_pick_up").lowercased()
        if isPickup == "true" || isPickup == "1" { return nil }
        let orderId = CarrierJSON.str(item, "order_id")
        let status = CarrierJSON.str(CarrierJSON.dict(item["order_status_info"]), "info")
        guard !orderId.isEmpty, !status.isEmpty else { return nil }
        if skipWords.contains(where: { status.contains($0) }) { return nil }
        let products = CarrierJSON.list(item["product"])
        let firstProduct = products.first ?? [:]
        let name = CarrierJSON.str(firstProduct, "product_name")
        let baseTitle = name.isEmpty ? "小米商城订单" : name
        let title = products.count > 1 ? "\(baseTitle) 等 \(products.count) 件" : baseTitle
        let pic = ParcelParser.imageURL(CarrierJSON.str(firstProduct, "image_url"))
        let signed = JDParcelParser.isOrderCompleted(status)
        let ordered = ShanghaiTimestamp.normalize(CarrierJSON.str(item, "add_time"))
        var parcel = ParcelItem(
            mailNo: "",
            company: "小米商城",
            status: status,
            title: title,
            station: "",
            pickupCode: "",
            statusCode: signed ? "SIGNED" : (status.contains("待发货") || status.contains("配货") ? "WAIT_SEND" : "TRANSPORT"),
            imageURL: pic,
            time: ordered,
            signedDate: signed ? ordered : "",
            sourceDesc: "小米商城",
            goodsNum: products.count
        )
        parcel.carrierSource = "小米"
        parcel.sourceCode = "MI"
        parcel.sourceIcon = "RECEIVE"
        parcel.isSentParcel = false
        parcel.orderId = "mi:" + orderId
        parcel.shopName = "小米商城"
        if !ordered.isEmpty { parcel.orderCreatedAt = ordered }
        return parcel
    }

    static func parseMiDetail(_ json: [String: Any]) -> (mailNo: String, company: String, nodes: [TraceNode]) {
        let data = CarrierJSON.dict(json["data"])
        let delivers = CarrierJSON.list(data["delivers"]).filter { isWaybill(CarrierJSON.str($0, "express_sn")) }
        guard let first = delivers.first else { return ("", "", []) }
        let mailNo = CarrierJSON.str(first, "express_sn").uppercased()
        let company = CarrierJSON.str(first, "express_name")
        let nodes = CarrierJSON.list(first["express_trace"]).compactMap { t -> TraceNode? in
            let text = CarrierJSON.str(t, "track")
            guard !text.isEmpty else { return nil }
            let time = ShanghaiTimestamp.normalize(CarrierJSON.str(t, "time"))
            return TraceNode(time: time, text: text)
        }.sorted { $0.time > $1.time }
        return (mailNo, company, nodes)
    }

    static func parseHWOrder(_ item: [String: Any]) -> ParcelItem? {
        let ext = CarrierJSON.dict(item["ordBaseExt"])
        if CarrierJSON.str(ext, "cancelFlag") == "1" { return nil }
        let deliveryMode = CarrierJSON.str(item, "deliveryMode")
        if deliveryMode == "2" || deliveryMode == "6" { return nil }
        let orderCode = CarrierJSON.str(item, "orderCode")
        let rawStatus = CarrierJSON.str(item, "status", "orderStatus")
        var status = hwStatusMap[rawStatus] ?? ""
        if status.isEmpty && ["1", "2", "3"].contains(rawStatus) && CarrierJSON.str(item, "paymentStatus") == "1" {
            status = "等待出库"
        }
        guard !orderCode.isEmpty, !status.isEmpty else { return nil }
        let goods = CarrierJSON.list(item["ordItemList"]).isEmpty
            ? CarrierJSON.list(item["orderItemList"])
            : CarrierJSON.list(item["ordItemList"])
        let firstGoods = goods.first ?? [:]
        let name = CarrierJSON.str(firstGoods, "skuName")
        let baseTitle = name.isEmpty ? "华为商城订单" : name
        let title = goods.count > 1 ? "\(baseTitle) 等 \(goods.count) 件" : baseTitle
        let photoName = CarrierJSON.str(firstGoods, "photoName")
        let photoPath = CarrierJSON.str(firstGoods, "photoPath").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let pic = photoName.isEmpty ? "" : "https://res.vmallres.com/pimages/\(photoPath.isEmpty ? "" : photoPath + "/")428_428_\(photoName)"
        let signed = rawStatus == "7"
        let ordered = ShanghaiTimestamp.normalize(CarrierJSON.str(item, "orderDate"))
        let completed = ShanghaiTimestamp.normalize(CarrierJSON.str(item, "completeDate"))
        var parcel = ParcelItem(
            mailNo: "",
            company: "华为商城",
            status: status,
            title: title,
            station: "",
            pickupCode: "",
            statusCode: signed ? "SIGNED" : (["4", "5", "501"].contains(rawStatus) || status == "等待出库" ? "WAIT_SEND" : "TRANSPORT"),
            imageURL: pic,
            time: completed.isEmpty ? ordered : completed,
            signedDate: signed ? (completed.isEmpty ? ordered : completed) : "",
            sourceDesc: "华为商城",
            goodsNum: goods.count
        )
        parcel.carrierSource = "华为"
        parcel.sourceCode = "HW"
        parcel.sourceIcon = "RECEIVE"
        parcel.isSentParcel = false
        parcel.orderId = "hw:" + orderCode
        parcel.shopName = "华为商城"
        if !ordered.isEmpty { parcel.orderCreatedAt = ordered }
        return parcel
    }

    static func parseHWDetail(_ json: [String: Any]) -> (mailNo: String, company: String, nodes: [TraceNode]) {
        var mailNo = ""
        var company = ""
        var logs: [TraceNode] = []
        func walk(_ node: Any?) {
            guard let node else { return }
            if let list = node as? [Any] {
                for item in list { walk(item) }
                return
            }
            guard let dict = node as? [String: Any] else { return }
            let own = CarrierJSON.dict(dict["orderLogisticsInfo"]).isEmpty ? dict : CarrierJSON.dict(dict["orderLogisticsInfo"])
            let bill = CarrierJSON.str(own, "logisticsRefId", "logisticsNumbers")
            if isWaybill(bill) {
                let ltype = CarrierJSON.str(own, "logisticsType")
                if !ltype.isEmpty && ltype != "0" { return }
                if mailNo.isEmpty { mailNo = bill.uppercased() }
                if company.isEmpty { company = CarrierJSON.str(own, "logisticsName", "expressName") }
            }
            let text = CarrierJSON.str(dict, "logDescription", "disposeInfo")
            if !text.isEmpty && CarrierJSON.str(dict, "logType") != "1" {
                let time = ShanghaiTimestamp.normalize(CarrierJSON.str(dict, "disposeTimeInfo", "disposeDate"))
                logs.append(TraceNode(time: time, text: text))
            }
            for child in dict.values { walk(child) }
        }
        if json["orderDetail"] != nil || json["orderDetails"] != nil {
            walk(json)
        }
        return (mailNo, company, logs.sorted { $0.time > $1.time })
    }
}


// MARK: - 多渠道合并（纯 Foundation，可独立回归测试）

enum ParcelMerger {
    private static func isGenericTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        return t.hasPrefix("顺丰 尾号 ") || t.hasPrefix("京东快递 尾号 ") || t.hasPrefix("尾号 ")
            || t.hasSuffix("的包裹") || t == "京东订单" || t == "拼多多订单"
            || t == "小米商城订单" || t == "华为商城订单" || t == "驿站的包裹"
    }

    private static func combineSource(_ current: String?, _ incoming: String?) -> String? {
        let parts = ((current ?? "").split(separator: "+") + (incoming ?? "").split(separator: "+"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: "+")
    }

    private static func mergeInto(_ existing: inout ParcelItem, from incoming: ParcelItem) {
        let wasArrived = existing.isArrived
        let wasSigned = existing.isSigned
        if existing.mailNo.isEmpty && !incoming.mailNo.isEmpty {
            existing.mailNo = incoming.mailNo
        }
        if existing.orderId == nil { existing.orderId = incoming.orderId }
        if isGenericTitle(existing.title) && !isGenericTitle(incoming.title) {
            existing.title = incoming.title
        } else if existing.title.isEmpty {
            existing.title = incoming.title
        }
        if existing.imageURL.isEmpty && !incoming.imageURL.isEmpty {
            existing.imageURL = incoming.imageURL
        }
        if existing.logoURL.isEmpty && !incoming.logoURL.isEmpty {
            existing.logoURL = incoming.logoURL
        }
        if (existing.shopName ?? "").isEmpty, let shop = incoming.shopName, !shop.isEmpty {
            existing.shopName = shop
        }
        if existing.pickupCode.isEmpty && !incoming.pickupCode.isEmpty && !wasSigned && !incoming.isSigned {
            existing.pickupCode = incoming.pickupCode
            existing.codeHidden = false
        }
        if existing.station.isEmpty { existing.station = incoming.station }
        if (existing.stationAddress ?? "").isEmpty { existing.stationAddress = incoming.stationAddress }
        if (existing.boxSpot ?? "").isEmpty { existing.boxSpot = incoming.boxSpot }
        if existing.latest.isEmpty { existing.latest = incoming.latest }
        if existing.time.isEmpty || (incoming.time.count >= 16 && existing.time.count >= 16 && incoming.time > existing.time) {
            existing.time = incoming.time
        }
        if existing.carrierCode == nil { existing.carrierCode = incoming.carrierCode }
        if existing.company.isEmpty || (["京东", "拼多多", "小米商城", "华为商城"].contains(existing.company) && !incoming.company.isEmpty && !["京东", "拼多多", "小米商城", "华为商城"].contains(incoming.company)) {
            existing.company = incoming.company
        }
        if existing.receiver.isEmpty { existing.receiver = incoming.receiver }
        if existing.senderName == nil { existing.senderName = incoming.senderName }
        if existing.courierName == nil { existing.courierName = incoming.courierName }
        if existing.orderCreatedAt == nil { existing.orderCreatedAt = incoming.orderCreatedAt }
        if existing.stationPhone.isEmpty { existing.stationPhone = incoming.stationPhone }
        if existing.officeTime.isEmpty { existing.officeTime = incoming.officeTime }
        if existing.postmanMobile.isEmpty { existing.postmanMobile = incoming.postmanMobile }
        if existing.eta.isEmpty && !wasSigned { existing.eta = incoming.eta }
        if incoming.isSigned && (existing.signedDate.isEmpty || (incoming.signedDate.count >= 16 && existing.signedDate.count >= 16 && incoming.signedDate > existing.signedDate)) {
            existing.signedDate = incoming.signedDate
        }
        if existing.receiverPhone == nil { existing.receiverPhone = incoming.receiverPhone }
        if existing.sourceDesc.isEmpty { existing.sourceDesc = incoming.sourceDesc }
        if !existing.isFriend && incoming.isFriend {
            existing.isFriend = true
            if existing.receiverRelation == nil { existing.receiverRelation = "1" }
        }
        if existing.bindingRemark == nil { existing.bindingRemark = incoming.bindingRemark }
        if existing.route.isEmpty { existing.route = incoming.route }
        if !wasSigned && incoming.isSigned {
            existing.status = incoming.status
            existing.statusCode = incoming.statusCode
            existing.pickupCode = ""
            existing.codeHidden = false
        } else if !wasSigned && !wasArrived && incoming.isArrived {
            existing.status = incoming.status
            existing.statusCode = incoming.statusCode
            if existing.pickupCode.isEmpty && !incoming.pickupCode.isEmpty {
                existing.pickupCode = incoming.pickupCode
                existing.codeHidden = false
            }
        } else if existing.status.isEmpty {
            existing.status = incoming.status
            existing.statusCode = incoming.statusCode
        }
        existing.carrierSource = combineSource(existing.carrierSource, incoming.carrierSource ?? incoming.sourceDesc)
    }

    /// 菜鸟为主，多渠道补漏：按运单号、订单号以及丰巢待取取件码去重合并。
    static func merge(cainiao: [ParcelItem], carriers: [ParcelItem]) -> [ParcelItem] {
        var result: [ParcelItem] = []
        var mailIndex: [String: Int] = [:]
        var orderIndex: [String: Int] = [:]

        func index(_ item: ParcelItem, at pos: Int) {
            let mailKey = item.mailNo.uppercased()
            if !mailKey.isEmpty { mailIndex[mailKey] = pos }
            if let oid = item.orderId?.lowercased(), !oid.isEmpty { orderIndex[oid] = pos }
        }

        for parcel in cainiao where parcel.isSentParcel != true {
            var p = parcel
            if p.carrierSource == nil { p.carrierSource = "菜鸟" }
            let mailKey = p.mailNo.uppercased()
            if !mailKey.isEmpty, let idx = mailIndex[mailKey] {
                mergeInto(&result[idx], from: p)
                index(result[idx], at: idx)
            } else {
                let idx = result.count
                result.append(p)
                index(p, at: idx)
            }
        }

        for carrier in carriers where carrier.isSentParcel != true {
            let mailKey = carrier.mailNo.uppercased()
            let orderKey = carrier.orderId?.lowercased() ?? ""
            var matchIdx: Int? = nil
            if !mailKey.isEmpty, let idx = mailIndex[mailKey] {
                matchIdx = idx
            } else if !orderKey.isEmpty, let idx = orderIndex[orderKey] {
                matchIdx = idx
            } else if carrier.carrierSource == "丰巢" && !carrier.pickupCode.isEmpty {
                let codeKey = carrier.pickupCode.uppercased()
                matchIdx = result.firstIndex {
                    !$0.isSigned && $0.isArrived && !$0.pickupCode.isEmpty && $0.pickupCode.uppercased() == codeKey
                }
            }
            if let idx = matchIdx {
                mergeInto(&result[idx], from: carrier)
                index(result[idx], at: idx)
            } else {
                let idx = result.count
                result.append(carrier)
                index(carrier, at: idx)
            }
        }
        return result
    }
}


// MARK: - 粘贴 Cookie 多格式解析（纯 Foundation，支持回归测试）

struct ParsedCookieItem: Equatable, Hashable {
    var name: String
    var value: String
    var domain: String?
}

enum PastedCookieParser {
    private static let setCookieAttributes: Set<String> = [
        "domain", "path", "expires", "max-age", "samesite", "priority",
        "partitioned", "httponly", "secure", "version", "comment", "charset"
    ]
    private static let ignoredHTTPHeaders: Set<String> = [
        "host", "user-agent", "accept", "accept-encoding", "accept-language",
        "content-type", "content-length", "origin", "referer", "referrer",
        "connection", "keep-alive", "cache-control", "pragma", "etag", "date",
        "server", "upgrade-insecure-requests", "x-requested-with", "x-forwarded-for",
        "authority", "method", "path", "scheme", "dnt", "te", "vary", "location",
        "via", "age", "expires", "last-modified", "if-none-match", "if-modified-since",
        "authorization", "anti-content", "verifyauthtoken", "pdd-config"
    ]
    private static let knownColonCookieKeys: [String: String] = [
        "pddaccesstoken": "PDDAccessToken",
        "accesstoken": "PDDAccessToken",
        "access_token": "PDDAccessToken",
        "access-token": "PDDAccessToken",
        "pdd_user_id": "pdd_user_id",
        "pdduid": "pdd_user_id",
        "pdduserid": "pdd_user_id",
        "pdd-user-id": "pdd_user_id",
        "api_uid": "api_uid",
        "pdd_user_uin": "pdd_user_uin",
        "_nano_fp": "_nano_fp",
        "pdd_vds": "pdd_vds"
    ]
    private static let quoteChars = CharacterSet(charactersIn: "\"'“”‘’")
    private static let curlHeaderSingleRegex = try! NSRegularExpression(pattern: #"(?i)(?:^|\s)(?:-H|--header)\s+\$?'([^']+)'"#)
    private static let curlHeaderDoubleRegex = try! NSRegularExpression(pattern: ##"(?i)(?:^|\s)(?:-H|--header)\s+"((?:\\.|[^"\\])+)""##)
    private static let curlCookieSingleRegex = try! NSRegularExpression(pattern: #"(?i)(?:^|\s)(?:-b|--cookie)\s+\$?'([^']+)'"#)
    private static let curlCookieDoubleRegex = try! NSRegularExpression(pattern: ##"(?i)(?:^|\s)(?:-b|--cookie)\s+"((?:\\.|[^"\\])+)""##)
    private static let queryUIDRegex = try! NSRegularExpression(pattern: ##"(?i)(?:[?&]|^)(?:pdduid|pdd_user_id)=(\d{4,20})(?:[&#\s"'“”‘’]|$)"##)
    private static let fallbackTokenRegex = try! NSRegularExpression(pattern: ##"(?i)(?:^|[^A-Za-z0-9_])(?:pddaccesstoken|access[_-]?token)["'“”‘’]?\s*(?:[:=]|：|＝)\s*["'“”‘’]?([A-Za-z0-9_.\-+=/]{16,256})["'“”‘’]?"##)
    private static let fallbackUIDRegex = try! NSRegularExpression(pattern: ##"(?i)(?:^|[^A-Za-z0-9_])(?:pdd_user_id|pdd-user-id|pdduid)["'“”‘’]?\s*(?:[:=]|：|＝)\s*["'“”‘’]?(\d{4,20})["'“”‘’]?"##)

    private static func sanitize(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0xFEFF, 0x200B, 0x200C, 0x200D, 0x2060:
                continue
            case 0x00A0:
                out.append(" ")
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripOuterQuotes(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count >= 2, let first = s.first, let last = s.last {
            if (first == "\"" && last == "\"")
                || (first == "'" && last == "'")
                || (first == "“" && last == "”")
                || (first == "‘" && last == "’") {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }
        return s
    }

    private static func isValidCookieName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128 else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x5F || v == 0x2D || v == 0x2E || v == 0x24 || v == 0x7E
        }
    }

    private static func cleanValue(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while v.hasSuffix(",") || v.hasSuffix(";") || v.hasSuffix("；") {
            v.removeLast()
            v = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        v = stripOuterQuotes(v)
        v = v.trimmingCharacters(in: quoteChars).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty, v.uppercased() != "EXPIRED", !v.contains("\n"), !v.contains("\r") else { return "" }
        return v
    }

    private static func domainMatches(_ candidate: String?, allowedDomains: [String]) -> Bool {
        guard !allowedDomains.isEmpty, let candidate else { return true }
        var clean = candidate.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if clean.contains("://"), let host = URL(string: candidate)?.host {
            clean = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        guard !clean.isEmpty else { return true }
        return allowedDomains.contains { allowed in
            let d = allowed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return clean == d || clean.hasSuffix("." + d)
        }
    }

    private static func appendItem(name rawName: String, value rawValue: String, domain: String? = nil,
                                   allowedDomains: [String], into out: inout [ParsedCookieItem]) {
        let name = stripOuterQuotes(rawName).trimmingCharacters(in: quoteChars).trimmingCharacters(in: .whitespacesAndNewlines)
        let value = cleanValue(rawValue)
        guard isValidCookieName(name), !setCookieAttributes.contains(name.lowercased()), !value.isEmpty else { return }
        guard domainMatches(domain, allowedDomains: allowedDomains) else { return }
        out.append(ParsedCookieItem(name: name, value: value, domain: domain))
    }

    private static func parseCookieList(_ text: String, domain: String? = nil,
                                        allowedDomains: [String], into out: inout [ParsedCookieItem]) {
        var working = stripOuterQuotes(text)
        if working.lowercased().hasPrefix("document.cookie") {
            let rest = working.dropFirst("document.cookie".count).trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.hasPrefix("=") || rest.hasPrefix("＝") {
                working = stripOuterQuotes(String(rest.dropFirst()))
            }
        }
        var segments = working.components(separatedBy: CharacterSet(charactersIn: ";；"))
        if segments.count == 1, let only = segments.first, only.contains("&") {
            let ampParts = only.components(separatedBy: "&")
            let allPairs = ampParts.count >= 2 && ampParts.allSatisfy { part in
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eq = trimmed.firstIndex(where: { $0 == "=" || $0 == "＝" }) else { return false }
                let k = stripOuterQuotes(String(trimmed[..<eq])).trimmingCharacters(in: quoteChars)
                return isValidCookieName(k)
            }
            if allPairs { segments = ampParts }
        }
        for rawSeg in segments {
            let seg = rawSeg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !seg.isEmpty else { continue }
            guard let eq = seg.firstIndex(where: { $0 == "=" || $0 == "＝" }) else { continue }
            let name = String(seg[..<eq])
            let value = String(seg[seg.index(after: eq)...])
            appendItem(name: name, value: value, domain: domain, allowedDomains: allowedDomains, into: &out)
        }
    }

    private static func parseSetCookieValue(_ text: String, allowedDomains: [String], into out: inout [ParsedCookieItem]) {
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ";；"))
        guard let first = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              let eq = first.firstIndex(where: { $0 == "=" || $0 == "＝" }) else { return }
        var domain: String? = nil
        for attr in parts.dropFirst() {
            let trimmed = attr.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let aEq = trimmed.firstIndex(of: "=") else { continue }
            if trimmed[..<aEq].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "domain" {
                domain = String(trimmed[trimmed.index(after: aEq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let name = String(first[..<eq])
        let value = String(first[first.index(after: eq)...])
        appendItem(name: name, value: value, domain: domain, allowedDomains: allowedDomains, into: &out)
    }

    private static func extractQueryUID(in text: String) -> String? {
        let ns = text as NSString
        guard let match = queryUIDRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func isIgnoredHeader(_ lowerKey: String) -> Bool {
        ignoredHTTPHeaders.contains(lowerKey)
            || lowerKey.hasPrefix(":")
            || lowerKey.hasPrefix("sec-")
            || lowerKey.hasPrefix("x-")
    }

    private static func parseHeaderOrCookieLine(_ rawLine: String, allowedDomains: [String],
                                                into out: inout [ParsedCookieItem], fallbackUID: inout String) {
        var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        while line.hasSuffix(",") {
            line.removeLast()
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !line.isEmpty else { return }
        if fallbackUID.isEmpty, let uid = extractQueryUID(in: line) {
            fallbackUID = uid
        }
        let upper = line.uppercased()
        if upper.hasPrefix("GET ") || upper.hasPrefix("POST ") || upper.hasPrefix("PUT ")
            || upper.hasPrefix("DELETE ") || upper.hasPrefix("HEAD ") || upper.hasPrefix("OPTIONS ")
            || upper.hasPrefix("PATCH ") || line.lowercased().hasPrefix("http://") || line.lowercased().hasPrefix("https://") {
            return
        }

        let searchStart = line.hasPrefix(":") ? line.index(after: line.startIndex) : line.startIndex
        let colonIdx = line[searchStart...].firstIndex(where: { $0 == ":" || $0 == "：" })
        let eqIdx = line.firstIndex(where: { $0 == "=" || $0 == "＝" })
        if let colonIdx, (eqIdx == nil || colonIdx < eqIdx!) {
            let rawKey = String(line[..<colonIdx])
            let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = stripOuterQuotes(rawKey).trimmingCharacters(in: quoteChars).trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerKey = key.lowercased()
            if ["cookie", "cookies", "pdd_cookie", "pddcookie"].contains(lowerKey) {
                parseCookieList(rawVal, allowedDomains: allowedDomains, into: &out)
                return
            }
            if lowerKey == "set-cookie" {
                parseSetCookieValue(rawVal, allowedDomains: allowedDomains, into: &out)
                return
            }
            if let canonical = knownColonCookieKeys[lowerKey] {
                appendItem(name: canonical, value: rawVal, allowedDomains: allowedDomains, into: &out)
                return
            }
            if isIgnoredHeader(lowerKey) {
                return
            }
            // 未识别的 ASCII HTTP 请求头（如 Cache-Control / Keep-Alive）不误作 Cookie；中文前缀备注则继续解析冒号后的内容。
            if eqIdx == nil { return }
            if !key.isEmpty && key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) { return }
            parseCookieList(rawVal, allowedDomains: allowedDomains, into: &out)
            return
        }
        parseCookieList(line, allowedDomains: allowedDomains, into: &out)
    }

    private static func parseJSON(_ object: Any, allowedDomains: [String], into out: inout [ParsedCookieItem], depth: Int = 0) {
        guard depth < 6 else { return }
        if let array = object as? [Any] {
            for element in array {
                guard let dict = element as? [String: Any] else { continue }
                let rawName = CarrierJSON.str(dict, "name", "key")
                let rawVal = CarrierJSON.str(dict, "value")
                guard !rawName.isEmpty, !rawVal.isEmpty else { continue }
                let lower = rawName.lowercased()
                let domain = CarrierJSON.str(dict, "domain", "host", "url")
                let domOpt = domain.isEmpty ? nil : domain
                if ["cookie", "cookies"].contains(lower) {
                    parseCookieList(rawVal, domain: domOpt, allowedDomains: allowedDomains, into: &out)
                } else if lower == "set-cookie" {
                    parseSetCookieValue(rawVal, allowedDomains: allowedDomains, into: &out)
                } else if let canonical = knownColonCookieKeys[lower] {
                    appendItem(name: canonical, value: rawVal, domain: domOpt, allowedDomains: allowedDomains, into: &out)
                } else if !isIgnoredHeader(lower) {
                    appendItem(name: rawName, value: rawVal, domain: domOpt, allowedDomains: allowedDomains, into: &out)
                }
            }
            return
        }
        guard let dict = object as? [String: Any] else { return }
        if let singleName = (dict["name"] as? String) ?? (dict["key"] as? String), !singleName.isEmpty,
           dict["value"] != nil {
            parseJSON([dict], allowedDomains: allowedDomains, into: &out, depth: depth + 1)
            return
        }
        for containerKey in ["cookies", "data", "list", "headers", "request"] {
            if let nested = dict[containerKey], (nested is [Any] || nested is [String: Any]) {
                parseJSON(nested, allowedDomains: allowedDomains, into: &out, depth: depth + 1)
            }
        }
        for key in dict.keys.sorted() {
            let lower = key.lowercased()
            let val = dict[key]
            if val is [Any] || val is [String: Any] || val is Bool || val is NSNull {
                if lower == "set-cookie", let arr = val as? [String] {
                    for s in arr { parseSetCookieValue(s, allowedDomains: allowedDomains, into: &out) }
                }
                continue
            }
            let strVal = CarrierJSON.str(dict, key)
            guard !strVal.isEmpty else { continue }
            if ["cookie", "cookies", "pdd_cookie", "pddcookie"].contains(lower) {
                parseCookieList(strVal, allowedDomains: allowedDomains, into: &out)
            } else if lower == "set-cookie" {
                parseSetCookieValue(strVal, allowedDomains: allowedDomains, into: &out)
            } else if let canonical = knownColonCookieKeys[lower] {
                appendItem(name: canonical, value: strVal, allowedDomains: allowedDomains, into: &out)
            } else if !isIgnoredHeader(lower) && !["cookies", "data", "list", "headers", "request"].contains(lower) {
                if !strVal.contains("://") && !strVal.contains(" ") {
                    appendItem(name: key, value: strVal, allowedDomains: allowedDomains, into: &out)
                }
            }
        }
    }

    private static func parseCurl(_ text: String, allowedDomains: [String]) -> [ParsedCookieItem] {
        var flattened = text
            .replacingOccurrences(of: "\\\r\n", with: " ")
            .replacingOccurrences(of: "\\\n", with: " ")
            .replacingOccurrences(of: "^\r\n", with: " ")
            .replacingOccurrences(of: "^\n", with: " ")
        if flattened.contains("^\"") {
            flattened = flattened.replacingOccurrences(of: "^\"", with: "\"")
        }
        var out: [ParsedCookieItem] = []
        var fallbackUID = extractQueryUID(in: flattened) ?? ""
        let ns = flattened as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for regex in [curlCookieSingleRegex, curlCookieDoubleRegex] {
            for m in regex.matches(in: flattened, range: fullRange) where m.range(at: 1).location != NSNotFound {
                let captured = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "\\\"", with: "\"")
                parseCookieList(captured, allowedDomains: allowedDomains, into: &out)
            }
        }
        for regex in [curlHeaderSingleRegex, curlHeaderDoubleRegex] {
            for m in regex.matches(in: flattened, range: fullRange) where m.range(at: 1).location != NSNotFound {
                let captured = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "\\\"", with: "\"")
                parseHeaderOrCookieLine(captured, allowedDomains: allowedDomains, into: &out, fallbackUID: &fallbackUID)
            }
        }
        if !fallbackUID.isEmpty && !out.contains(where: { ["pdd_user_id", "pdduid"].contains($0.name.lowercased()) }) {
            out.append(ParsedCookieItem(name: "pdd_user_id", value: fallbackUID, domain: nil))
        }
        return deduplicate(out)
    }

    private static func deduplicate(_ items: [ParsedCookieItem]) -> [ParsedCookieItem] {
        var indexByKey: [String: Int] = [:]
        var result: [ParsedCookieItem] = []
        for item in items {
            let key = item.name.lowercased()
            if let existingIdx = indexByKey[key] {
                // 显式 PDDAccessToken 优先保留，其余取后者（如较新的 Set-Cookie）。
                if result[existingIdx].name == "PDDAccessToken" && item.name != "PDDAccessToken" {
                    continue
                }
                result[existingIdx] = item
            } else {
                indexByKey[key] = result.count
                result.append(item)
            }
        }
        return result
    }

    static func parse(_ rawText: String, allowedDomains: [String] = []) -> [ParsedCookieItem] {
        var cleaned = sanitize(rawText)
        guard !cleaned.isEmpty else { return [] }

        // 兼容被 JSON 字符串二次转义包裹的内容（如 "\"api_uid=1; PDDAccessToken=xxx\""）。
        if cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"") && cleaned.count >= 2,
           let data = cleaned.data(using: .utf8),
           let unescaped = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String {
            let trimmedUnescaped = sanitize(unescaped)
            if !trimmedUnescaped.isEmpty { cleaned = trimmedUnescaped }
        }

        if (cleaned.hasPrefix("[") && cleaned.hasSuffix("]"))
            || (cleaned.hasPrefix("{") && cleaned.hasSuffix("}")) {
            if let data = cleaned.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                var out: [ParsedCookieItem] = []
                parseJSON(obj, allowedDomains: allowedDomains, into: &out)
                if !out.isEmpty { return deduplicate(out) }
            }
        }

        let lower = cleaned.lowercased()
        if lower.hasPrefix("curl ") || lower.hasPrefix("curl\t")
            || cleaned.contains(" -H ") || cleaned.contains(" --header ")
            || cleaned.contains(" -b ") || cleaned.contains(" --cookie ") {
            let curlItems = parseCurl(cleaned, allowedDomains: allowedDomains)
            if !curlItems.isEmpty { return curlItems }
        }

        let unwrapped = stripOuterQuotes(cleaned)
        let lines = unwrapped.components(separatedBy: CharacterSet.newlines)
        var out: [ParsedCookieItem] = []
        var fallbackUID = ""

        for rawLine in lines {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.contains("\t") {
                if line.lowercased().hasPrefix("#httponly_") {
                    line = String(line.dropFirst("#httponly_".count))
                } else if line.hasPrefix("#") {
                    continue
                }
                let cols = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
                if cols.count >= 7,
                   ["true", "false"].contains(cols[1].lowercased()),
                   ["true", "false"].contains(cols[3].lowercased()) {
                    appendItem(name: cols[5], value: cols[6], domain: cols[0], allowedDomains: allowedDomains, into: &out)
                    continue
                }
                if cols.count >= 2 {
                    if cols[0].lowercased() == "name" && cols[1].lowercased() == "value" { continue }
                    let domCandidate = (cols.count >= 3 && cols[2].contains(".")) ? cols[2] : nil
                    appendItem(name: cols[0], value: cols[1], domain: domCandidate, allowedDomains: allowedDomains, into: &out)
                    continue
                }
            }
            if line.hasPrefix("#") || line.hasPrefix("//") { continue }
            parseHeaderOrCookieLine(line, allowedDomains: allowedDomains, into: &out, fallbackUID: &fallbackUID)
        }

        if !fallbackUID.isEmpty && !out.contains(where: { ["pdd_user_id", "pdduid"].contains($0.name.lowercased()) }) {
            out.append(ParsedCookieItem(name: "pdd_user_id", value: fallbackUID, domain: nil))
        }
        return deduplicate(out)
    }

    private static func isLikelyBareToken(_ text: String) -> Bool {
        guard (20...256).contains(text.count) else { return false }
        var hasLetter = false
        var hasDigit = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) {
                hasLetter = true
            } else if v >= 0x30 && v <= 0x39 {
                hasDigit = true
            } else if v == 0x5F || v == 0x2D || v == 0x2E {
                continue
            } else {
                return false
            }
        }
        return (hasLetter && hasDigit) || text.count >= 32
    }

    static func parsePDD(_ rawText: String) -> [ParsedCookieItem] {
        let pddDomains = ["yangkeduo.com", "pinduoduo.com"]
        func canonicalize(_ raw: [ParsedCookieItem]) -> [ParsedCookieItem] {
            var ordered: [ParsedCookieItem] = []
            var explicitToken = false
            for item in raw {
                let lower = item.name.lowercased()
                let canonical = knownColonCookieKeys[lower] ?? item.name
                let normalized = ParsedCookieItem(name: canonical, value: item.value, domain: ".yangkeduo.com")
                if canonical == "PDDAccessToken" {
                    let isExplicit = (lower == "pddaccesstoken")
                    if let idx = ordered.firstIndex(where: { $0.name == "PDDAccessToken" }) {
                        if isExplicit || !explicitToken {
                            ordered[idx] = normalized
                            if isExplicit { explicitToken = true }
                        }
                    } else {
                        ordered.append(normalized)
                        explicitToken = isExplicit
                    }
                } else if let idx = ordered.firstIndex(where: { $0.name.lowercased() == canonical.lowercased() }) {
                    ordered[idx] = normalized
                } else {
                    ordered.append(normalized)
                }
            }
            return ordered
        }

        let cleaned = sanitize(rawText)
        guard !cleaned.isEmpty else { return [] }

        var items = canonicalize(parse(cleaned, allowedDomains: pddDomains))

        // 支持 URL 编码后的 Cookie 串（如 PDDAccessToken%3Dxxx%3Bpdd_user_id%3D123）。
        if !items.contains(where: { $0.name == "PDDAccessToken" }),
           cleaned.range(of: "%3D", options: .caseInsensitive) != nil,
           let decoded = cleaned.removingPercentEncoding, decoded != cleaned {
            let decodedItems = canonicalize(parse(decoded, allowedDomains: pddDomains))
            if decodedItems.contains(where: { $0.name == "PDDAccessToken" }) {
                items = decodedItems
            }
        }

        // 兜底正则提取（如日志片段、非标准 JS 对象或带前缀文本中的 PDDAccessToken / AccessToken）。
        if !items.contains(where: { $0.name == "PDDAccessToken" }) {
            let searchTargets: [String] = {
                if let decoded = cleaned.removingPercentEncoding, decoded != cleaned {
                    return [cleaned, decoded]
                }
                return [cleaned]
            }()
            for target in searchTargets {
                let ns = target as NSString
                let range = NSRange(location: 0, length: ns.length)
                if let match = fallbackTokenRegex.firstMatch(in: target, range: range),
                   match.range(at: 1).location != NSNotFound {
                    let token = cleanValue(ns.substring(with: match.range(at: 1)))
                    if !token.isEmpty {
                        items.append(ParsedCookieItem(name: "PDDAccessToken", value: token, domain: ".yangkeduo.com"))
                        if !items.contains(where: { $0.name == "pdd_user_id" }),
                           let uidMatch = fallbackUIDRegex.firstMatch(in: target, range: range),
                           uidMatch.range(at: 1).location != NSNotFound {
                            let uid = cleanValue(ns.substring(with: uidMatch.range(at: 1)))
                            if !uid.isEmpty {
                                items.append(ParsedCookieItem(name: "pdd_user_id", value: uid, domain: ".yangkeduo.com"))
                            }
                        }
                        break
                    }
                }
            }
        }

        // 若粘贴的文本本身就是一个纯 PDDAccessToken 值，直接识别。
        if items.isEmpty {
            let bare = stripOuterQuotes(cleaned).trimmingCharacters(in: quoteChars).trimmingCharacters(in: .whitespacesAndNewlines)
            if isLikelyBareToken(bare) {
                return [ParsedCookieItem(name: "PDDAccessToken", value: bare, domain: ".yangkeduo.com")]
            }
        }
        return items
    }
}

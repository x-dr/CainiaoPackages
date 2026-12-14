import Foundation

func parcel(_ status: String, code: String = "", pickup: String = "", hidden: Bool = false) -> ParcelItem {
    ParcelItem(mailNo: "TEST001", company: "测试", status: status, title: "",
               station: "", pickupCode: pickup, codeHidden: hidden, statusCode: code)
}

let cases: [(String, String, Bool)] = [
    ("运输中", "UNSIGNED", false),
    ("尚未签收", "", false),
    ("待签收", "WAIT_SIGN", false),
    ("签收失败", "", false),
    ("拒绝签收", "", false),
    ("已签收", "", true),
    ("本人签收", "", true),
    ("签收成功", "", true),
    ("已取件", "", true),
    ("妥投", "", true),
    ("", "SIGNED", true),
    ("", "SIGN", true),
    ("", "DELIVERED", true),
    ("", "SIGNING", false)
]
for (status, code, expected) in cases {
    precondition(parcel(status, code: code).isSigned == expected,
                 "Unexpected signed status: \(status) / \(code)")
}
precondition(parcel("待取件", pickup: "1-2-3").isArrived)
precondition(parcel("待取件", hidden: true).isArrived)
precondition(!parcel("运输中").isArrived)
let sample = parcel("待取件", pickup: "1-2-3")
let data = try JSONEncoder().encode(sample)
let decoded = try JSONDecoder().decode(ParcelItem.self, from: data)
precondition(decoded == sample)
print("Parcel model regression checks passed (\(cases.count + 4) cases)")


// 以下均为虚构数据，仅保留接口结构，绝不提交真实物流记录。
let signed: [String: Any] = [
    "mailNo": "TEST-SIGNED", "logisticsStatus": "SIGN", "logisticsStatusDesc": "已签收",
    "showPickupCode": false, "pkgSource": "STATIONUNTAO",
    "featureObj": ["receiverPhoneRelation": "1", "bindingRemark": "测试备注"],
    "receiverTel": "130****0000",
    "packageStation": ["authCode": "needSms", "showAuthCode": false, "stationPackage": true,
                       "stationDeliveryAddress": "测试省^^^测试市^^^测试站",
                       "stationLat": "3000000", "stationLng": "12000000"],
    "guoguoBizPackInfoListJson": "null"
]
let completed = ParcelParser.parse(signed)!
precondition(completed.isSigned && !completed.isArrived && !completed.codeHidden && completed.pickupCode.isEmpty)
precondition(completed.receiver.isEmpty && completed.bindingRemark == "测试备注")
precondition(completed.receiverPhone == "130****0000" && completed.isFriend)
precondition(completed.stationAddress == "测试省测试市测试站" && completed.stationCoordinate == "30.0,120.0")
precondition(completed.sourceDesc == "末端非淘包裹")

let active: [String: Any] = [
    "mailNo": "TEST-TRANSIT", "logisticsStatus": "DELIVERING", "logisticsStatusDesc": "派送中",
    "pkgSource": "XIANYU", "showPickupCode": false,
    "guoguoBizPackInfoListJson": #"""
    [{"receiverName":"测试用户","senderAddr":"测试甲","receiverAddr":"测试乙","goodsNum":2,
    "feature":"{\"latitude\":\"30.5\",\"longitude\":\"120.5\"}",
    "packageItem":[{"itemTitle":"测试商品","itemPic":"i1/test.jpg"}]}]
    """#
]
let transit = ParcelParser.parse(active)!
precondition(!transit.isSigned && !transit.isArrived && transit.receiverRelation == nil)
precondition(transit.title == "测试商品" && transit.receiver == "测试用户" && transit.goodsNum == 2)
precondition(transit.route == "测试甲 → 测试乙" && transit.sourceDesc == "闲鱼")
precondition(transit.coordinate == "30.5,120.5" && transit.stationCoordinate == nil)
precondition(transit.imageURL == "https://img.alicdn.com/imgextra/i1/test.jpg")

let ready = ParcelParser.parse(["mailNo": "TEST-READY", "logisticsStatusDesc": "待取件",
                               "packageStation": ["authCode": "A-123", "showAuthCode": true],
                               "showPickupCode": true])!
precondition(ready.isArrived && ready.pickupCode == "A-123")
let concealed = ParcelParser.parse(["mailNo": "TEST-HIDDEN", "logisticsStatusDesc": "待取件",
                                   "packageStation": ["authCode": "A-123", "showAuthCode": false]])!
precondition(concealed.isArrived && concealed.pickupCode.isEmpty)
precondition(ParcelParser.parse(["mailNo": ""]) == nil)
// 虚构号码，验证客户端保留上游原值而不是强制掩码。
let unmasked = ParcelParser.parse(["mailNo": "TEST-PHONE", "receiverTel": "00000000000"])!
precondition(unmasked.receiverPhone == "00000000000")
print("Parcel parser regression checks passed (14 assertions)")


let tmall = ParcelParser.parse([
    "mailNo": "TEST-TMALL", "pkgSource": "TMALL",
    "guoguoBizPackInfoList": [["feature": #"{"sellerNick":"测**店"}"#]]
])!
precondition(tmall.shopName == "测**店")
let taobao = ParcelParser.parse([
    "mailNo": "TEST-TAOBAO", "pkgSource": "TAOBAO",
    "guoguoBizPackInfoListJson": #"[{"feature":"{\"sellerNick\":\"测试店铺\"}"}]"#
])!
precondition(taobao.shopName == "测试店铺")
let other = ParcelParser.parse(["mailNo": "TEST-OTHER", "pkgSource": "GENERAL_RECEIVER",
                                "senderName": "测试寄件人"])!
precondition(other.shopName == nil)
let preferred = ParcelParser.parse(["mailNo": "TEST-SHOP", "pkgSource": "TMALL",
                                    "shopName": "完整店铺名称", "sellerNick": "测**店"])!
precondition(preferred.shopName == "完整店铺名称")
let oldCache = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tmall)) as! [String: Any]
var previous = oldCache
previous.removeValue(forKey: "shopName")
let migrated = try JSONDecoder().decode(ParcelItem.self, from: JSONSerialization.data(withJSONObject: previous))
precondition(migrated.shopName == nil)
print("Shop name regression checks passed (5 assertions)")


let incoming = ParcelParser.parse(["mailNo": "FILTER-A", "partnerName": "申通快递",
    "pkgSource": "TMALL", "featureObj": ["receiverPhoneRelation": "0", "iconFromSource": "TMALL"],
    "logisticsStatus": "SIGN", "logisticsStatusDesc": "已签收",
    "guoguoBizPackInfoList": [["feature": #"{"tradeStatus":"CONSIGN"}"#]]])!
let delivering = ParcelParser.parse(["mailNo": "FILTER-B", "partnerName": "京东快递",
    "pkgSource": "XIANYU", "featureObj": ["receiverPhoneRelation": "1"],
    "logisticsStatus": "DELIVERING", "logisticsStatusDesc": "派送中"])!
let sent = ParcelParser.parse(["mailNo": "FILTER-C", "featureObj": ["iconFromSource": "SEND"],
    "logisticsStatusDesc": "运输中", "tradeStatus": "REFUND_SUCCESS"])!
var filter = ParcelFilter()
precondition(filter.isEmpty && filter.matches(incoming))
filter.toggle(.logistics, "已签收")
filter.toggle(.logistics, "派送中")
precondition(filter.matches(incoming) && filter.matches(delivering) && !filter.matches(sent))
filter.toggle(.carrier, "京东快递")
precondition(!filter.matches(incoming) && filter.matches(delivering))
filter.toggle(.carrier, "京东快递")
precondition(filter.count == 2 && filter.matches(incoming))
precondition(ParcelFilterGroup.kind.values(for: incoming) == ["收件"])
precondition(ParcelFilterGroup.kind.values(for: sent) == ["寄件"])
precondition(ParcelFilterGroup.owner.values(for: delivering) == ["亲友"])
precondition(ParcelFilterGroup.owner.values(for: incoming) == ["我的"])
precondition(ParcelFilterGroup.owner.values(for: sent) == ["未识别"])
precondition(ParcelFilterGroup.trade.values(for: incoming).isEmpty)
precondition(ParcelFilterGroup.trade.values(for: sent).isEmpty)
precondition(ParcelFilterGroup.carrier.options(in: [incoming, delivering]).count == 2)
precondition(ParcelFilterGroup.logistics.values(for: delivering) == ["派送中"])
print("Parcel filter regression checks passed (13 assertions)")


for platform in ["TAOBAO", "TMALL", "XIANYU"] {
    let confirmed = ParcelParser.parse(["mailNo": "TRADE-OK", "pkgSource": platform,
        "logisticsStatusDesc": "已签收",
        "guoguoBizPackInfoList": [["feature": #"{"tradeStatus":"TRADE_FINISHED"}"#]]])!
    precondition(ParcelFilterGroup.trade.values(for: confirmed) == ["已确认收货"])
    let refunded = ParcelParser.parse(["mailNo": "TRADE-REFUND", "pkgSource": platform,
        "tradeStatus": "REFUND_SUCCESS"])!
    precondition(ParcelFilterGroup.trade.values(for: refunded) == ["退款成功"])
}
for platform in ["GENERAL_RECEIVER", "STATIONUNTAO", "GUOGUO_QUERY", "XIAOHONGSHU"] {
    let unrelated = ParcelParser.parse(["mailNo": "TRADE-OTHER", "pkgSource": platform,
        "tradeStatus": "TRADE_FINISHED", "logisticsStatus": "SIGN"])!
    precondition(ParcelFilterGroup.trade.values(for: unrelated).isEmpty)
}
let legacyTrade = ParcelParser.parse(["mailNo": "TRADE-LEGACY", "pkgSourceDesc": "天猫",
    "tradeStatus": "CONFIRM_RECEIPT"])!
precondition(ParcelFilterGroup.trade.values(for: legacyTrade) == ["已确认收货"])
let noTrade = ParcelParser.parse(["mailNo": "TRADE-NONE", "pkgSource": "TMALL",
    "logisticsStatus": "SIGN"])!
precondition(ParcelFilterGroup.trade.values(for: noTrade).isEmpty)
print("Trade channel regression checks passed (12 assertions)")


// Account groups use the actual logged-in data sources, not carrier company or marketplace.
var accountParcel = parcel("运输中")
accountParcel.company = "中通快递"
accountParcel.sourceDesc = "淘宝"
precondition(ParcelAccountSource.sources(for: accountParcel) == [.unknown])
accountParcel.carrierSource = "菜鸟"
precondition(ParcelAccountSource.sources(for: accountParcel) == [.cainiao])
accountParcel.carrierSource = "中通"
precondition(ParcelAccountSource.sources(for: accountParcel) == [.zto])
accountParcel.carrierSource = "圆通"
precondition(ParcelAccountSource.sources(for: accountParcel) == [.yto])
accountParcel.carrierSource = "菜鸟+中通"
precondition(ParcelAccountSource.sources(for: accountParcel) == [.cainiao, .zto])
precondition(ParcelAccountSource.cainiao.matches(accountParcel) && ParcelAccountSource.zto.matches(accountParcel))
precondition(!ParcelAccountSource.yto.matches(accountParcel))
accountParcel.carrierSource = " 菜鸟 + 圆通 + 中通 + 菜鸟 "
precondition(ParcelAccountSource.sources(for: accountParcel) == [.cainiao, .zto, .yto])
accountParcel.isSentParcel = true
accountParcel.carrierSource = "圆通"
precondition(ParcelAccountSource.yto.matches(accountParcel))
accountParcel.carrierSource = ""
precondition(ParcelAccountSource.sources(for: accountParcel) == [.unknown])
print("Parcel account source regression checks passed (10 assertions)")

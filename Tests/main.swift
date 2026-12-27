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
    ("", "SIGNING", false),
    ("完成", "TRANSPORT", true),
    ("已完成", "", true),
    ("订单完成", "", true),
    ("配送完成", "", true),
    ("未完成", "SIGNED", false),
    ("待完成", "", false),
    ("部分完成", "", false),
    ("揽收完成", "", false),
    ("待收货", "", false)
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


// Synthetic ZTO WAP fixtures: no real tokens, waybills, names, addresses or phone numbers.
let ztoFixture: [String: Any] = [
    "billCode": "TEST-ZTO-1", "orderBillStatus": "SIGNED", "isReceiver": false,
    "contactTag": "家人", "senderName": "测试寄件方", "receiveName": "测试收件人",
    "orderCreateTime": 1796730128000 as Int64, "senderCity": "测试甲", "receiveCity": "测试乙",
    "orderChannel": ["code": "PDD", "name": ""], "pickAgent": NSNull(),
    "latestTrace": ["traceTypeCode": "SIGNED", "traceSceneCode": "SIGNED_PICKUP",
        "traceTypeDesc": "已签收", "traceTime": 1796982994000 as Int64,
        "traceDescText": "测试完整轨迹", "traceAgentPointName": "测试驿站",
        "traceCourierName": "测试快递员", "traceCourierPhone": "00000000000",
        "traceDesc": [["type": "AGENT_PHONE", "value": "00000000000"]]]
]
let zto = ZTOParcelParser.parse(ztoFixture, sent: false)!
precondition(zto.isSigned && !zto.isArrived && zto.pickupCode.isEmpty)
precondition(zto.isFriend && zto.receiverRelation == "1" && zto.bindingRemark == "家人")
precondition(zto.senderName == "测试寄件方" && zto.title.isEmpty && zto.shopName == nil)
precondition(zto.sourceDesc == "拼多多" && zto.carrierSource == "中通")
precondition(zto.latest == "测试完整轨迹" && zto.station == "测试驿站")
precondition(zto.stationPhone == "00000000000" && zto.courierName == "测试快递员")
precondition(zto.time == "2026-12-11 17:56:34" && zto.signedDate == zto.time)
precondition(zto.orderCreatedAt != nil && zto.consignDate.isEmpty)
precondition(ParcelFilterGroup.kind.values(for: zto) == ["收件"])
precondition(ParcelAccountSource.zto.matches(zto) && !ParcelAccountSource.cainiao.matches(zto))
let ztoFragments = ZTOParcelParser.nodes(from: [["traceTime": "1796982994000", "traceDesc": [["type": "TEXT", "value": "测试"], ["type": "TEXT", "value": "轨迹"]]]])
precondition(ztoFragments.first?.text == "测试轨迹" && ztoFragments.first?.time == zto.time)
let ztoNegative = ZTOParcelParser.parse(["waybillCode": "TEST-ZTO-2", "latestTrace": ["traceTypeDesc": "未签收"]], sent: false)!
precondition(!ztoNegative.isSigned)
let ztoSent = ZTOParcelParser.parse(["waybillCode": "TEST-ZTO-3", "isReceiver": false], sent: true)!
precondition(ztoSent.isSentParcel == true && !ztoSent.isFriend)
var ztoOwn = ztoFixture
ztoOwn["isReceiver"] = true
precondition(ZTOParcelParser.parse(ztoOwn, sent: false)?.isFriend == false)
print("ZTO WAP parser regression checks passed")


// Cancellation is not a provider error; classify by type/domain/code, never text.
precondition(RequestCancellation.isCancellation(CancellationError()))
precondition(RequestCancellation.isCancellation(URLError(.cancelled)))
precondition(RequestCancellation.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
precondition(!RequestCancellation.isCancellation(URLError(.timedOut)))
precondition(!RequestCancellation.isCancellation(NSError(domain: "Other", code: NSURLErrorCancelled)))
do {
    try RequestCancellation.rethrowIfCancelled(URLError(.cancelled))
    preconditionFailure("URLSession cancellation must be propagated")
} catch is CancellationError {
} catch {
    preconditionFailure("unexpected cancellation type")
}
precondition(TrackingNumber.normalize("  test-123\n") == "TEST-123")
precondition(TrackingNumber.isValid(" test-123 "))
precondition(!TrackingNumber.isValid("TEST 123"))
precondition(!TrackingNumber.isValid("测试123"))
precondition(!TrackingNumber.isValid("12"))
precondition(!TrackingNumber.isValid(String(repeating: "A", count: 65)))
print("Cancellation and tracking number regression checks passed")


// Request policy and strict pagination fixtures (no live credentials).
precondition(ReadRequestPolicy.retryableHTTP(503))
precondition(!ReadRequestPolicy.retryableHTTP(429))
precondition(!ReadRequestPolicy.retryableHTTP(401))
precondition(ReadRequestPolicy.retryableError(URLError(.timedOut)))
precondition(!ReadRequestPolicy.retryableError(URLError(.cancelled)))
precondition(!ReadRequestPolicy.retryableError(URLError(.serverCertificateUntrusted)))
precondition(CarrierJSON.page(from: ["result": ["items": [[String: Any]](), "totalPage": 1]])?.items.isEmpty == true)
precondition(CarrierJSON.page(from: ["result": ["items": "broken"]]) == nil)
precondition(CarrierJSON.page(from: ["result": ["totalCount": 0]]) == nil)
precondition(ReadPagination.hasMore(page: 1, rawCount: 2, pageSize: 50, accumulated: 2, totalPages: 3, totalCount: nil))
precondition(!ReadPagination.hasMore(page: 1, rawCount: 2, pageSize: 50, accumulated: 2, totalPages: 1, totalCount: 2))
precondition(!ReadPagination.hasMore(page: 1, rawCount: 2, pageSize: 50, accumulated: 2, totalPages: nil, totalCount: nil))
print("Read request and pagination regression checks passed")


// Account status must not confuse credentials with verified remote access.
precondition(AccountSyncState.resolve(identity: nil, checkedIdentity: "old", result: .verified) == .notLoggedIn)
precondition(AccountSyncState.resolve(identity: "new", checkedIdentity: "old", result: .verified) == .saved)
precondition(AccountSyncState.resolve(identity: "same", checkedIdentity: "same", result: .verified) == .verified)
precondition(AccountSyncState.resolve(identity: "same", checkedIdentity: "same", result: .expired) == .expired)
precondition(AccountSyncState.resolve(identity: "same", checkedIdentity: "same", result: .failed) == .failed)
precondition(!AccountSyncState.notLoggedIn.hasCredentials)
precondition(AccountSyncState.expired.hasCredentials)
precondition(!AccountSyncState.expired.canSync)
precondition(!AccountSyncState.notLoggedIn.canSync)
precondition(AccountSyncState.saved.canSync)
precondition(AccountSyncState.failed.canSync)
print("Account status regression checks passed")

precondition(CarrierSessionStatus.ztoExpired(httpStatus: 200, code: "S209", authenticated: true))
precondition(CarrierSessionStatus.ztoExpired(httpStatus: 200, code: "S208", authenticated: true))
precondition(CarrierSessionStatus.ztoExpired(httpStatus: 401, code: "", authenticated: true))
precondition(!CarrierSessionStatus.ztoExpired(httpStatus: 503, code: "", authenticated: true))
precondition(!CarrierSessionStatus.ztoExpired(httpStatus: 401, code: "S209", authenticated: false))
precondition(CarrierSessionStatus.ytoExpired(httpStatus: 200, code: "10001", authenticated: true))
precondition(!CarrierSessionStatus.ytoExpired(httpStatus: 200, code: "10001", authenticated: false))
print("Provider expiration regression checks passed")


// Multi-select copy: stable selection order, deduplication across tabs, and newline output.
var trackingSelection = TrackingNumberSelection()
trackingSelection.add([" ZTO123456 ", "yto987654", "zto123456", "", "BAD\nLINE"])
precondition(trackingSelection.count == 2)
precondition(trackingSelection.clipboardText == "ZTO123456\nyto987654")
trackingSelection.toggle("zto123456")
precondition(trackingSelection.clipboardText == "yto987654")
trackingSelection.add(["JD123456", "YTO987654"])
precondition(trackingSelection.clipboardText == "yto987654\nJD123456")
trackingSelection.remove(["jd123456"])
precondition(trackingSelection.count == 1)
trackingSelection.clear()
precondition(trackingSelection.clipboardText.isEmpty)
print("Tracking number multi-selection regression checks passed")


let snapshotA = ChannelSnapshot(identity: "a", packages: [parcel("运输中")])
let snapshotB = ChannelSnapshot(identity: "b", packages: [parcel("已签收")])
let retained = AccountCachePolicy.matching(["zto": snapshotA, "yto": snapshotB], identities: ["zto": "a", "yto": "new"])
precondition(retained.count == 1 && retained["zto"]?.identity == "a")
precondition(AccountCachePolicy.matching(["zto": snapshotA], identities: [:]).isEmpty)
let encodedCheck = try JSONEncoder().encode(AccountCheck(identity: "test", state: .expired, checkedAt: Date(timeIntervalSince1970: 1), lastSuccess: nil))
let decodedCheck = try JSONDecoder().decode(AccountCheck.self, from: encodedCheck)
precondition(decodedCheck.state == .expired)
print("Account cache isolation and persistence regression checks passed")


let now = Date(timeIntervalSince1970: 1_000_000)
let recentSigned = ChannelSnapshot(identity: "a", packages: [parcel("已签收")], updatedAt: now, fullSyncAt: now)
precondition(SyncWindowPolicy.days(previous: recentSigned, now: now, forceFull: false) == 30)
precondition(SyncWindowPolicy.days(previous: recentSigned, now: now, forceFull: true) == 180)
precondition(SyncWindowPolicy.days(previous: recentSigned, now: now.addingTimeInterval(86400), forceFull: false) == 180)
precondition(SyncWindowPolicy.days(previous: snapshotA, now: now, forceFull: false) == 180)
precondition(SyncWindowPolicy.merging(previous: [parcel("运输中")], fresh: [parcel("已签收")], full: false).first?.isSigned == true)
precondition(SyncWindowPolicy.merging(previous: [parcel("运输中")], fresh: [], full: false).count == 1)
precondition(SyncWindowPolicy.merging(previous: [parcel("运输中")], fresh: [], full: true).isEmpty)
var memo = ExpiringCache<String>()
memo.insert("value", for: "accountA", now: now)
precondition(memo.value(for: "accountA", now: now) == "value")
precondition(memo.value(for: "accountB", now: now) == nil)
precondition(memo.value(for: "accountA", now: now.addingTimeInterval(301)) == nil)
print("Incremental sync and cache TTL regression checks passed")


var stationParcel = parcel("待取件", pickup: "3-2-105")
stationParcel.station = "驿站 A"
let stationGroups = ParcelPresentation.stationGroups([stationParcel, parcel("运输中")])
precondition(stationGroups.count == 2)
precondition(ParcelPresentation.selectedPickupCodes(["TEST001"], parcels: [stationParcel]) == ["3-2-105"])
precondition(ParcelPresentation.selectedPickupCodes(["TEST001"], parcels: [parcel("已签收", pickup: "OLD")]).isEmpty)
precondition(ParcelPresentation.archivable(["test001"], parcels: [parcel("已签收")]) == Set(["TEST001"]))
precondition(ParcelPresentation.archivable(["TEST001"], parcels: [stationParcel]).isEmpty)
precondition(ParcelNotes.key(scope: "accountA", mailNo: "abc") != ParcelNotes.key(scope: "accountB", mailNo: "abc"))
precondition(ParcelNotes.normalized(String(repeating: "a", count: 200)).count == 160)
print("Parcel grouping, batch actions and scoped notes regression checks passed")


// YTO parser regression checks (negative signed protection + receiver classification).
let ytoRecv = YTOParcelParser.parse([
    "mailNo": "YT0000000001", "orderStatusName": "派送中",
    "trackInfoDto": ["opCode": "710", "description": "正在派送", "opTime": "2026-12-20 10:00:00"]
], sent: false)!
precondition(!ytoRecv.isSigned && ytoRecv.carrierCode == "YTO")
precondition(ParcelFilterGroup.kind.values(for: ytoRecv) == ["收件"])
let ytoNeg = YTOParcelParser.parse(["mailNo": "YT0000000002", "orderStatusName": "未签收"], sent: false)!
precondition(!ytoNeg.isSigned && ytoNeg.statusCode != "SIGN")
let ytoSigned = YTOParcelParser.parse([
    "mailNo": "YT0000000003", "orderStatusName": "已签收",
    "trackInfoDto": ["opCode": "745", "opTime": "2026-12-21 12:00:00", "description": "本人签收"]
], sent: false)!
precondition(ytoSigned.isSigned && ytoSigned.signedDate == "2026-12-21 12:00:00")
let ytoSent = YTOParcelParser.parse(["mailNo": "YT0000000004", "orderStatusName": "运输中"], sent: true)!
precondition(ytoSent.isSentParcel == true && ParcelFilterGroup.kind.values(for: ytoSent) == ["寄件"])
print("YTO parser regression checks passed")


// SF Express parser regression checks.
let sfNodes = SFParcelParser.nodes(from: [
    ["scanDateTime": "2026-12-20 09:00:00", "remark": "已到达【测试菜鸟驿站】，取件码：8-2-109，联系<a>13000000000</a>"]
])
precondition(sfNodes.count == 1 && !sfNodes[0].text.contains("<a>"))
let sfItem = SFParcelParser.parse([
    "waybillno": "SF1234567890", "waybillStatus": 11,
    "originOld": "深圳市", "destinationOld": "上海市"
], nodes: sfNodes)!
precondition(sfItem.isArrived && sfItem.pickupCode == "8-2-109" && sfItem.station == "测试菜鸟驿站")
precondition(sfItem.route == "深圳市 → 上海市" && sfItem.postmanMobile == "13000000000")
precondition(ParcelAccountSource.sf.matches(sfItem))
let sfDone = SFParcelParser.parse(["waybillno": "SF0000000002", "waybillStatus": 4, "endTime": "2026-12-21 18:00:00"])!
precondition(sfDone.isSigned && sfDone.signedDate == "2026-12-21 18:00:00")
precondition(SFParcelParser.parse(["waybillno": "SF0000000003", "waybillStatus": 99]) == nil)
let sfDelivering = SFParcelParser.parse(["waybillno": "SF0000000004", "waybillStatus": 3])!
precondition(sfDelivering.isDelivering && !sfDelivering.isArrived && !sfDelivering.isSigned)
let sfDetail = SFParcelParser.parseDetail([
    "consignedTm": "2026-12-27 07:45:01",
    "deliverEmpCode": "",
    "consigneeEmpCode": "100001",
    "sourceCityName": "测试市A",
    "destCityName": "测试市B",
    "consignorAddr": "测试省测试市A工业园1栋",
    "addresseeAddr": "测试省测试市B测试路1号",
    "pickupAddr": "测试服务点",
    "waybillFees": [
        ["feeCode": "1", "feeName": "运费", "feeAmt": 7.0, "currencyCode": "CNY"],
        ["feeCode": "2", "feeName": "保价费", "feeAmt": 2.5, "currencyCode": "CNY"]
    ]
])
precondition(!sfDetail.isEmpty && sfDetail.consignedAt == "2026-12-27 07:45:01")
precondition(sfDetail.route == "测试市A → 测试市B")
precondition(sfDetail.consignorAddress == "测试省测试市A工业园1栋" && sfDetail.addresseeAddress == "测试省测试市B测试路1号")
precondition(sfDetail.pickupAddress == "测试服务点" && sfDetail.feeSummary == "运费 ¥7 · 保价费 ¥2.5")
let sfHiddenFee = SFParcelParser.parseDetail([
    "isHideFee": true,
    "waybillFees": [["feeCode": "1", "feeName": "运费", "feeAmt": 12.0, "currencyCode": "CNY"]]
])
precondition(sfHiddenFee.feeSummary.isEmpty)
print("SF parser regression checks passed")


// Fengchao parser regression checks.
let fcItems = FCParcelParser.parseCabinets([[
    "address": "测试小区东门",
    "boxes": [[
        "location": "A区03号柜",
        "packages": [
            ["expressId": "SF1234567890", "companyName": "顺丰速运", "code": "668899", "sendTm": "2026-12-20 11:00:00"],
            ["expressId": "FC-SHORT", "companyName": "圆通速递", "code": "112233", "sendTm": "2026-12-20 12:00:00"]
        ]
    ]]
]])
precondition(fcItems.count == 2)
precondition(fcItems[0].mailNo == "SF1234567890" && fcItems[0].pickupCode == "668899" && fcItems[0].boxSpot == "A区03号柜")
precondition(fcItems[0].station == "丰巢 测试小区东门")
precondition(fcItems[1].mailNo.isEmpty && fcItems[1].id == "fc:FC-SHORT" && fcItems[1].pickupCode == "112233")
print("Fengchao parser regression checks passed")


// JD Express & JD Mall order parser regression checks.
let jdExpress = JDParcelParser.parseExpress([
    "baseOrderInfo": ["customOrderNo": "JDVA00000001", "cusBaseInfo": ["orderStatus": 9, "orderStatusName": "待自提"]],
    "goodsInfos": [["goodsName": "测试键盘"]],
    "shipmentInfo": [
        "receiveCode": "5-1-208", "pickupCode": "WRONG-SENDER-CODE",
        "endStation": ["stationName": "京东测试自提点", "telephone": "010-00000000", "addressInfo": ["address": "测试路1号"],
                       "staffInfo": ["staffName": "测试员", "staffTelephone": "13000000001"]]
    ]
])!
precondition(jdExpress.isArrived && jdExpress.pickupCode == "5-1-208" && jdExpress.station == "京东测试自提点")
precondition(jdExpress.courierName == "测试员" && ParcelAccountSource.jd.matches(jdExpress))
let jdOrder = JDParcelParser.parseOrder([
    "orderId": "100020003000", "orderStatusShow": "正在派送", "shopName": "京东自营测试店",
    "wareInfoList": [["wname": "测试耳机", "imageurl": "//img.jd.com/test.jpg"]],
    "promptInfo": ["content": "预计%%%送达", "variableList": ["明天12:00"]]
])!
precondition(jdOrder.orderId == "jd:100020003000" && jdOrder.shopName == "京东自营测试店" && jdOrder.imageURL == "https://img.jd.com/test.jpg")
precondition(JDParcelParser.parseOrder(["orderId": "100020003001", "orderStatusShow": "已取消"]) == nil)
let jdTrackParsed = JDParcelParser.parseOrderTrack(from: [
    "carrierInfos": [["waybillNumber": "JDVA00000001", "carrierName": "京东快递"]],
    "virtualNumberInfo": ["virtualNumber": "9988", "stationName": "测试柜"],
    "orderMessageList": [
        ["message": "收货地址：测试省测试市", "crateTime": "2026-12-20 08:00:00"],
        ["message": "您的快件已到达测试柜", "crateTime": "2026-12-20 10:00:00"]
    ]
])
precondition(jdTrackParsed.mailNo == "JDVA00000001" && jdTrackParsed.pickupCode == "9988" && jdTrackParsed.nodes.count == 1)

// JD completed status ("完成"), deep floor JSON / stringified JSON / multi-floor track parsing, and cross-linking.
let jdCompletedOrder = JDParcelParser.parseOrder([
    "orderId": "3718477001335595", "orderStatusShow": "完成", "shopName": "测试京东自营店",
    "dataSubmit": "2026-12-20 21:25:02",
    "wareInfoList": [["wname": "测试数据线", "imageurl": "//img.jd.com/cable.jpg"]]
])!
precondition(jdCompletedOrder.isSigned && jdCompletedOrder.statusCode == "SIGNED" && jdCompletedOrder.signedDate == "2026-12-20 21:25:02")
precondition(!JDParcelParser.isOrderCompleted("未完成") && !JDParcelParser.isOrderCompleted("待收货") && JDParcelParser.isOrderCompleted("完成"))
let jdVirtualOrder = JDParcelParser.parseOrder([
    "orderId": "352459831699", "orderStatusShow": "完成", "shopName": "保障服务"
])!
precondition(jdVirtualOrder.isSigned && JDParcelParser.isLikelyVirtualOrder(jdVirtualOrder))
let jdDeepTrack = JDParcelParser.parseOrderTrack(from: [
    "code": "0",
    "body": #"{"result":{"floors":[{"bId":"empty","data":{"orderMessageList":[],"carrierInfos":[]}},{"bId":"addrOnly","data":{"orderMessageList":[{"message":"收货地址：测试路1号","crateTime":"2026-12-20 08:00:00"}]}},{"bId":"track","data":{"orderTrack":{"packageList":[{"carrierInfos":[{"waybillNumber":"JDVA00009999-1-1-","carrierName":""}],"orderMessageList":[{"message":"已下单","crateTime":"2026-12-20 21:26:00"},{"message":"您的订单已签收","crateTime":"2026-12-21 15:10:00"}]}]}}}]}}"#
], excludingOrderId: "3718477001335595")
precondition(jdDeepTrack.mailNo == "JDVA00009999" && jdDeepTrack.company == "京东快递")
precondition(jdDeepTrack.nodes.count == 2 && jdDeepTrack.nodes[0].text == "您的订单已签收")
let jdLinked = JDParcelParser.linkExpressAndMallOrders(
    expressPairs: [(parcel: jdExpress, raw: ["baseOrderInfo": ["customOrderNo": "JDVA00000001", "busiOrderNo": "3718477001335595"]])],
    mallPairs: [(parcel: jdCompletedOrder, raw: ["orderId": "3718477001335595"])]
)
precondition(jdLinked.count == 1 && jdLinked[0].mailNo == "JDVA00000001")
print("JD parser regression checks passed")


// PDD orders, stations, and express page regression checks.
let pddRaw: [String: Any] = [
    "orders": [
        ["type": 2, "orders": [
            ["orderSn": "261220-111111", "orderStatusPrompt": "已发货", "orderGoods": [["goodsName": "测试日用品", "thumbUrl": "https://img.pddpic.com/a.jpg"]], "mall": ["mallName": "测试拼店"]],
            ["orderSn": "261220-222222", "orderStatusPrompt": "已取消", "orderGoods": [[String: Any]]()]
        ]]
    ]
]
let pddExtracted = PDDParcelParser.extractOrders(from: pddRaw)
precondition(pddExtracted.count == 2)
let pddOrder = PDDParcelParser.parseOrder(pddExtracted[0])!
precondition(pddOrder.orderId == "pdd:261220-111111" && pddOrder.shopName == "测试拼店")
precondition(PDDParcelParser.parseOrder(pddExtracted[1]) == nil)
let pddStations = PDDParcelParser.parseStations(from: [
    "combine_list": [[
        "station_name": "多多测试驿站",
        "combine_track_list": [
            ["tracking_number": "JT1234567890", "order_sn": "261220-111111", "pick_code": "取件码：4-3-21", "pickup_status": 0, "ship_name": "极兔速递"],
            ["tracking_number": "JT0000000000", "pickup_status": 1, "pick_code": "OLD"]
        ]
    ]]
])
precondition(pddStations.count == 1 && pddStations[0].pickupCode == "4-3-21" && pddStations[0].station == "多多测试驿站")

// PDD pasted cookie multi-format regression checks (synthetic tokens only).
func pddToken(_ items: [ParsedCookieItem]) -> String {
    items.first(where: { $0.name == "PDDAccessToken" })?.value ?? ""
}
func pddUID(_ items: [ParsedCookieItem]) -> String {
    items.first(where: { $0.name == "pdd_user_id" })?.value ?? ""
}
let pddStd = PastedCookieParser.parsePDD("Cookie: api_uid=CiU001==; PDDAccessToken=TESTTOKEN1234567890ABCDEF; pdd_user_id=9001001")
precondition(pddToken(pddStd) == "TESTTOKEN1234567890ABCDEF" && pddUID(pddStd) == "9001001")
precondition(pddStd.first(where: { $0.name == "api_uid" })?.value == "CiU001==")

let pddJSONArray = PastedCookieParser.parsePDD(#"""
[
  {"domain": ".yangkeduo.com", "name": "PDDAccessToken", "value": "JSONTOKEN1234567890ABCDEF", "httpOnly": true},
  {"domain": ".pinduoduo.com", "name": "pdd_user_id", "value": "9001002"},
  {"domain": ".other-site.example", "name": "unrelated", "value": "skipme"}
]
"""#)
precondition(pddToken(pddJSONArray) == "JSONTOKEN1234567890ABCDEF" && pddUID(pddJSONArray) == "9001002")
precondition(!pddJSONArray.contains(where: { $0.name == "unrelated" }))

let pddJSONHeaders = PastedCookieParser.parsePDD(#"""
{"Host": "mobile.yangkeduo.com", "AccessToken": "HDRTOKEN1234567890ABCDEF", "Cookie": "api_uid=CiU002==; pdd_user_id=9001003"}
"""#)
precondition(pddToken(pddJSONHeaders) == "HDRTOKEN1234567890ABCDEF" && pddUID(pddJSONHeaders) == "9001003")
precondition(!pddJSONHeaders.contains(where: { $0.name.lowercased() == "host" }))

let pddSetCookie = PastedCookieParser.parsePDD("""
Set-Cookie: PDDAccessToken=SETTOKEN1234567890ABCDEF; Domain=.yangkeduo.com; Path=/; HttpOnly; Secure
Set-Cookie: pdd_user_id=9001004; Domain=.yangkeduo.com; Path=/
""")
precondition(pddToken(pddSetCookie) == "SETTOKEN1234567890ABCDEF" && pddUID(pddSetCookie) == "9001004")
precondition(!pddSetCookie.contains(where: { ["domain", "path"].contains($0.name.lowercased()) }))

let pddCurl = PastedCookieParser.parsePDD("""
curl 'https://mobile.yangkeduo.com/proxy/api/api/aristotle/order_list_v4?pdduid=9001005' \\
  -H 'AccessToken: CURLTOKEN1234567890ABCDEF' \\
  -b 'api_uid=CiU005=='
""")
precondition(pddToken(pddCurl) == "CURLTOKEN1234567890ABCDEF" && pddUID(pddCurl) == "9001005")
precondition(pddCurl.first(where: { $0.name == "api_uid" })?.value == "CiU005==")

let pddRawHTTP = PastedCookieParser.parsePDD("""
POST /proxy/api/api/aristotle/order_list_v4?pdduid=9001006 HTTP/2
:authority: mobile.yangkeduo.com
:path: /proxy/api/api/aristotle/order_list_v4?pdduid=9001006&ignored=1;fake=2
content-type: application/json;charset=UTF-8
accesstoken: HTTPTOKEN1234567890ABCDEF
cookie: api_uid=CiU006==
""")
precondition(pddToken(pddRawHTTP) == "HTTPTOKEN1234567890ABCDEF" && pddUID(pddRawHTTP) == "9001006")
precondition(!pddRawHTTP.contains(where: { ["charset", "fake", "ignored"].contains($0.name.lowercased()) }))

let pddNetscape = PastedCookieParser.parsePDD("""
# Netscape HTTP Cookie File
#HttpOnly_.yangkeduo.com\tTRUE\t/\tTRUE\t1893456000\tPDDAccessToken\tNETSCAPETOKEN1234567890AB
.yangkeduo.com\tTRUE\t/\tFALSE\t1893456000\tpdd_user_id\t9001007
""")
precondition(pddToken(pddNetscape) == "NETSCAPETOKEN1234567890AB" && pddUID(pddNetscape) == "9001007")

let pddDevToolsTSV = PastedCookieParser.parsePDD("PDDAccessToken\tTSVTOKEN1234567890ABCDEF\t.yangkeduo.com\t/\t2028-01-01\t24\t✓")
precondition(pddToken(pddDevToolsTSV) == "TSVTOKEN1234567890ABCDEF")

let pddQuoted = PastedCookieParser.parsePDD("\"cookie\": \"pddaccesstoken=QUOTEDTOKEN1234567890ABC; pdduid=9001008\",")
precondition(pddToken(pddQuoted) == "QUOTEDTOKEN1234567890ABC" && pddUID(pddQuoted) == "9001008")

let pddEncoded = PastedCookieParser.parsePDD("PDDAccessToken%3DENCTOKEN1234567890ABCDEF%3B%20pdd_user_id%3D9001009")
precondition(pddToken(pddEncoded) == "ENCTOKEN1234567890ABCDEF" && pddUID(pddEncoded) == "9001009")

let pddBare = PastedCookieParser.parsePDD("BARETOKEN1234567890ABCDEF123456")
precondition(pddToken(pddBare) == "BARETOKEN1234567890ABCDEF123456")

let pddDocCookie = PastedCookieParser.parsePDD("api_uid=CiU010==; _nano_fp=Xpxxx; pdd_user_id=9001010")
precondition(pddToken(pddDocCookie).isEmpty && pddUID(pddDocCookie) == "9001010")

let pddExpiredOnly = PastedCookieParser.parsePDD("PDDAccessToken=EXPIRED; pdd_user_id=9001011")
precondition(pddToken(pddExpiredOnly).isEmpty && pddUID(pddExpiredOnly) == "9001011")

precondition(PastedCookieParser.parsePDD("https://mobile.yangkeduo.com/orders.html").isEmpty)
precondition(PastedCookieParser.parsePDD("not a valid cookie").isEmpty)
print("PDD parser & cookie import regression checks passed")


// Xiaomi & Huawei store parser regression checks.
let miOrder = StoreParcelParser.parseMiOrder([
    "order_id": "5261200001", "order_status_info": ["info": "已发货"],
    "product": [["product_name": "测试手机", "image_url": "https://cdn.cnbj0.fds.api.mi-img.com/a.png"]],
    "add_time": "2026-12-20 09:00:00"
])!
precondition(miOrder.orderId == "mi:5261200001" && miOrder.shopName == "小米商城")
precondition(StoreParcelParser.parseMiOrder(["order_id": "5261200002", "pickup_info": ["is_pick_up": true], "order_status_info": ["info": "已发货"]]) == nil)
let miDetail = StoreParcelParser.parseMiDetail(["data": ["delivers": [["express_sn": "SF1234567890", "express_name": "顺丰速运", "express_trace": [["time": "2026-12-20 12:00:00", "track": "已揽收"]]]]]])
precondition(miDetail.mailNo == "SF1234567890" && miDetail.nodes.count == 1)
let hwOrder = StoreParcelParser.parseHWOrder([
    "orderCode": "202612200001", "status": 6, "deliveryMode": 1,
    "ordItemList": [["skuName": "测试平板", "photoPath": "/p/", "photoName": "pic.png"]]
])!
precondition(hwOrder.orderId == "hw:202612200001" && hwOrder.imageURL == "https://res.vmallres.com/pimages/p/428_428_pic.png")
precondition(StoreParcelParser.parseHWOrder(["orderCode": "202612200002", "status": 6, "deliveryMode": 2]) == nil)
let hwDetail = StoreParcelParser.parseHWDetail([
    "orderDetail": [
        "logistics": [
            ["logisticsRefId": "INVOICE99999", "logisticsType": "1", "logisticsName": "发票"],
            ["logisticsRefId": "SF9988776655", "logisticsType": "0", "logisticsName": "顺丰速运"]
        ],
        "logs": [
            ["logType": "1", "logDescription": "内部审核", "disposeTimeInfo": "2026-12-20 08:00:00"],
            ["logType": "2", "logDescription": "快件已发出", "disposeTimeInfo": "2026-12-20 09:00:00"]
        ]
    ]
])
precondition(hwDetail.mailNo == "SF9988776655" && hwDetail.nodes.count == 1 && hwDetail.nodes[0].text == "快件已发出")
print("Store (Xiaomi/Huawei) parser regression checks passed")


// HTML JSON extractor, ASN.1 SPKI->PKCS#1 unwrapper, and strict percent encoding checks.
let sampleHTML = #"<html><script>window.rawData = {"orders":[{"orderSn":"A1","note":"hello \"world\" {}"}]};</script></html>"#
let extractedHTML = HTMLJSONExtractor.extract(from: sampleHTML, markerPattern: #"window\.rawData\s*="#)
precondition(extractedHTML != nil && (extractedHTML?["orders"] as? [[String: Any]])?.count == 1)
precondition(HTMLJSONExtractor.extract(from: "window.rawData = null;", markerPattern: #"window\.rawData\s*="#) == nil)
let pkcs1Sample = Data([0x30, 0x06, 0x02, 0x01, 0x05, 0x02, 0x01, 0x03]) // SEQUENCE { INT 5, INT 3 }
let spkiSample = Data([0x30, 0x0F, 0x30, 0x02, 0x05, 0x00, 0x03, 0x09, 0x00]) + pkcs1Sample
precondition(ASN1RSAKey.pkcs1PublicKeyData(fromPEMOrBase64: spkiSample.base64EncodedString()) == pkcs1Sample)
precondition(ASN1RSAKey.pkcs1PublicKeyData(fromPEMOrBase64: pkcs1Sample.base64EncodedString()) == pkcs1Sample)
precondition(StrictPercentEncoding.encode("a+b/c=d") == "a%2Bb%2Fc%3Dd")
print("HTML extractor, ASN.1 RSA key, and strict encoding regression checks passed")


// Multi-channel merging & scoped archives & provider session status checks.
var miEnriched = miOrder
miEnriched.mailNo = "SF1234567890"
let mergedAll = ParcelMerger.merge(cainiao: [], carriers: [sfItem, miEnriched, fcItems[0], pddOrder, pddStations[0]])
precondition(mergedAll.count == 2)
let mergedSF = mergedAll.first { $0.mailNo == "SF1234567890" }!
precondition(mergedSF.title == "测试手机" && mergedSF.shopName == "小米商城" && mergedSF.boxSpot == "A区03号柜")
precondition(ParcelAccountSource.sources(for: mergedSF) == [.sf, .mi, .fc])
let mergedPDD = mergedAll.first { $0.orderId == "pdd:261220-111111" }!
precondition(mergedPDD.mailNo == "JT1234567890" && mergedPDD.isArrived && mergedPDD.pickupCode == "4-3-21")

// Account-scoped archives must not bleed across account scopes.
ParcelArchives.save(["TEST-ARCH-A"], scope: "scope-unit-A")
ParcelArchives.save([], scope: "scope-unit-B")
precondition(ParcelArchives.load(scope: "scope-unit-A").contains("TEST-ARCH-A"))
precondition(ParcelArchives.load(scope: "scope-unit-B").isEmpty)
ParcelArchives.save([], scope: "scope-unit-A")

precondition(CarrierSessionStatus.sfExpired(httpStatus: 200, code: 121, authenticated: true))
precondition(!CarrierSessionStatus.sfExpired(httpStatus: 200, code: 0, authenticated: true))
precondition(CarrierSessionStatus.fcExpired(httpStatus: 401, authenticated: true))
precondition(CarrierSessionStatus.jdExpired(httpStatus: 200, code: "3", authenticated: true))
precondition(CarrierSessionStatus.pddExpired(httpStatus: 200, code: "40001", authenticated: true))
precondition(CarrierSessionStatus.miExpired(httpStatus: 200, code: "10001002", authenticated: true))
precondition(CarrierSessionStatus.hwExpired(httpStatus: 200, code: "200001", authenticated: true))
print("Multi-channel merge, scoped archives and provider expiration checks passed")

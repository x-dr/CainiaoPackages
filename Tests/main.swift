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

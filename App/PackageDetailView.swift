import SwiftUI
import UIKit

struct PackageDetailView: View {
    let parcel: ParcelItem
    @State private var nodes: [TraceNode] = []
    @State private var loading = true
    @State private var error: String?
    @State private var extraMailNo = ""
    @State private var extraCompany = ""
    @State private var extraPickupCode = ""
    @State private var extraStation = ""
    @State private var extraStationAddress = ""
    @State private var extraCourierName = ""
    @State private var extraCourierPhone = ""

    private var displayMailNo: String {
        parcel.mailNo.isEmpty ? extraMailNo : parcel.mailNo
    }
    private var displayCompany: String {
        if !extraCompany.isEmpty && (parcel.company.isEmpty || parcel.company == "京东") {
            return extraCompany
        }
        return parcel.company
    }
    private var displayTrackingText: String {
        if !displayMailNo.isEmpty { return displayMailNo }
        return parcel.displayTrackingNumber
    }

    private var displayPickupCode: String {
        parcel.pickupCode.isEmpty ? extraPickupCode : parcel.pickupCode
    }
    private var displayStation: String {
        parcel.station.isEmpty ? extraStation : parcel.station
    }
    private var displayStationAddress: String {
        (parcel.stationAddress?.isEmpty == false ? parcel.stationAddress : nil) ?? extraStationAddress
    }
    private var displayCourierName: String {
        (parcel.courierName?.isEmpty == false ? parcel.courierName : nil) ?? extraCourierName
    }
    private var displayPostmanMobile: String {
        parcel.postmanMobile.isEmpty ? extraCourierPhone : parcel.postmanMobile
    }
    private var rawOrderNumber: String {
        guard let oid = parcel.orderId, let idx = oid.firstIndex(of: ":") else { return "" }
        return String(oid[oid.index(after: idx)...])
    }

    private func telURL(_ raw: String) -> URL? {
        let allowed = Set("0123456789+*#-")
        let cleaned = String(raw.filter { allowed.contains($0) })
        guard cleaned.count >= 5 else { return nil }
        return URL(string: "tel:\(cleaned)")
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        ParcelBadge(title: ParcelAppearance.statusTitle(parcel),
                                    color: ParcelAppearance.statusColor(parcel),
                                    symbol: ParcelAppearance.statusIcon(parcel))
                        Spacer()
                        if parcel.isFriend { ParcelBadge(title: "亲友件", color: .purple) }
                        if parcel.isSentParcel == true { ParcelBadge(title: "寄件", color: .orange) }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ParcelThumbnail(parcel: parcel, size: 62)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(parcel.title.isEmpty ? (parcel.company.isEmpty ? "快递包裹" : parcel.company + "包裹") : parcel.title)
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            if !displayCompany.isEmpty {
                                Text(displayCompany).font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let shop = parcel.shopName, !shop.isEmpty {
                                Label(shop, systemImage: "storefront").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !displayTrackingText.isEmpty {
                        HStack {
                            Text(displayTrackingText).font(.subheadline.monospaced()).textSelection(.enabled)
                            Spacer(minLength: 4)
                            let copyValue = displayMailNo.isEmpty ? rawOrderNumber : displayMailNo
                            if !copyValue.isEmpty {
                                Button {
                                    UIPasteboard.general.string = copyValue
                                    UISelectionFeedbackGenerator().selectionChanged()
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(displayMailNo.isEmpty ? "复制订单号" : "复制运单号")
                            }
                        }
                    }
                    if !parcel.route.isEmpty {
                        Label(parcel.route, systemImage: "arrow.left.arrow.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if parcel.isSigned, !parcel.signedSortKey.isEmpty {
                        Label("签收 · " + parcel.signedSortKey, systemImage: "clock")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !parcel.isSigned && (!displayPickupCode.isEmpty || parcel.codeHidden || !displayStation.isEmpty) {
                        VStack(alignment: .leading, spacing: 6) {
                            if !displayPickupCode.isEmpty {
                                HStack {
                                    Label("取件码", systemImage: "qrcode").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(displayPickupCode).font(.title2.bold().monospaced())
                                        .contextMenu { ParcelCopyButton(title: "复制取件码", value: displayPickupCode) }
                                }
                            } else if parcel.codeHidden {
                                Text("取件码见短信 / 菜鸟 App").font(.subheadline)
                            }
                            if !displayStation.isEmpty {
                                let spot = (parcel.boxSpot?.isEmpty == false) ? " · \(parcel.boxSpot!)" : ""
                                Text(displayStation + spot).font(.caption)
                            }
                        }
                        .foregroundStyle(.green)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.vertical, 5)
                .contextMenu {
                    ParcelCopyMenu(parcel: parcel,
                                   overrideMailNo: extraMailNo,
                                   overridePickupCode: extraPickupCode,
                                   overrideStation: extraStation,
                                   overrideStationAddress: extraStationAddress)
                }
            }

            Section("物流轨迹") {
                if loading {
                    HStack { ProgressView(); Text("正在获取物流轨迹…").font(.subheadline) }
                } else if !nodes.isEmpty {
                    ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                        ParcelTraceRow(node: node, isFirst: index == 0, isLast: index == nodes.count - 1)
                            .listRowSeparator(.hidden)
                    }
                } else if let error {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                    Button("重新加载") {
                        Task {
                            loading = true
                            self.error = nil
                            await loadTrace(force: true)
                            loading = false
                        }
                    }
                } else {
                    Text("暂无轨迹").font(.subheadline).foregroundStyle(.secondary)
                }
            }

            Section("包裹信息") {
                CopyableParcelField("店铺", value: parcel.shopName ?? "")
                CopyableParcelField("订单号", value: rawOrderNumber, monospaced: true)
                CopyableParcelField("寄件方", value: parcel.senderName ?? "")
                CopyableParcelField("收件人", value: parcel.receiver)
                CopyableParcelField("绑定备注", value: parcel.bindingRemark ?? "")
                CopyableParcelField("收件号码", value: parcel.receiverPhone ?? "")
                CopyableParcelField("数据来源", value: parcel.carrierSource ?? "")
                CopyableParcelField("电商来源", value: parcel.sourceDesc)
                if parcel.goodsNum > 0 { LabeledContent("件数", value: "\(parcel.goodsNum)").font(.subheadline) }
                CopyableParcelField("订单创建时间", value: parcel.orderCreatedAt ?? "")
                CopyableParcelField("揽收时间", value: parcel.consignDate)
                if !parcel.isSigned { CopyableParcelField("送达相关时间", value: parcel.eta) }
                CopyableParcelField("签收时间", value: parcel.signedDate)
            }
            Section("配送与联系") {
                CopyableParcelField("驿站", value: displayStation)
                CopyableParcelField("格口位置", value: parcel.boxSpot ?? "")
                CopyableParcelField("驿站地址", value: displayStationAddress)
                CopyableParcelField("驿站营业", value: parcel.officeTime)
                CopyableParcelField("详细地址", value: parcel.detailAddress)
                CopyableParcelField("快递员姓名", value: displayCourierName)
                if !displayPostmanMobile.isEmpty {
                    if let url = telURL(displayPostmanMobile) {
                        LabeledContent("快递员电话") {
                            Link(displayPostmanMobile, destination: url)
                                .contextMenu { ParcelCopyButton(title: "复制快递员电话", value: displayPostmanMobile) }
                        }.font(.subheadline)
                    } else {
                        CopyableParcelField("快递员电话", value: displayPostmanMobile)
                    }
                }
                if !parcel.stationPhone.isEmpty {
                    if let url = telURL(parcel.stationPhone) {
                        LabeledContent("驿站电话") {
                            Link(parcel.stationPhone, destination: url)
                                .contextMenu { ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone) }
                        }.font(.subheadline)
                    } else {
                        CopyableParcelField("驿站电话", value: parcel.stationPhone)
                    }
                }
                if !parcel.coordinate.isEmpty, let url = URL(string: "https://maps.apple.com/?q=\(parcel.coordinate)") {
                    LabeledContent("订单关联坐标") {
                        Link(parcel.coordinate, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制订单关联坐标", value: parcel.coordinate) }
                    }.font(.subheadline)
                }
                if let coordinate = parcel.stationCoordinate, let url = URL(string: "https://maps.apple.com/?q=\(coordinate)") {
                    LabeledContent("驿站坐标") {
                        Link(coordinate, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制驿站坐标", value: coordinate) }
                    }.font(.subheadline)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ParcelAppearance.canvas)
        .navigationTitle("包裹详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadTrace()
            loading = false
        }
    }

    private func loadTrace(force: Bool = false) async {
        guard !Task.isCancelled else { return }
        let source = parcel.carrierSource ?? ""
        var effectiveMailNo = parcel.mailNo
        let orderId = parcel.orderId ?? ""
        var triedDedicatedChannel = false

        // 1. 中通：详情接口可补充取件码/驿站。
        if source.contains("中通"), !effectiveMailNo.isEmpty {
            triedDedicatedChannel = true
            do {
                let detail = try await ZTOClient.shared.detail(mailNo: effectiveMailNo, force: force)
                guard !Task.isCancelled else { return }
                extraPickupCode = detail.pickupCode
                extraStation = detail.station
                extraStationAddress = detail.stationAddress
                if !detail.nodes.isEmpty {
                    nodes = detail.nodes
                    error = nil
                    return
                }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
            do {
                let trace = try await ZTOClient.shared.trace(mailNo: effectiveMailNo, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            }
        }

        // 2. 顺丰：查官网轨迹并补查派件员信息。
        if (source.contains("顺丰") || effectiveMailNo.uppercased().hasPrefix("SF")),
           !effectiveMailNo.isEmpty, (try? SFClient.accountIdentity()) != nil {
            triedDedicatedChannel = true
            if let man = await SFClient.shared.courierDetail(mailNo: effectiveMailNo) {
                extraCourierName = man.name
                extraCourierPhone = man.phone
            }
            do {
                let trace = try await SFClient.shared.trace(mailNo: effectiveMailNo, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
        }

        // 3. 京东：京东快递或商城订单轨迹 + 运单号反查 + 快递员。
        if (source.contains("京东") || effectiveMailNo.uppercased().hasPrefix("JD") || orderId.hasPrefix("jd:")),
           (try? JDClient.accountIdentity()) != nil {
            triedDedicatedChannel = true
            do {
                let detail = try await JDClient.shared.detail(mailNo: effectiveMailNo, orderId: parcel.orderId, force: force)
                guard !Task.isCancelled else { return }
                if !detail.mailNo.isEmpty {
                    extraMailNo = detail.mailNo
                    if effectiveMailNo.isEmpty { effectiveMailNo = detail.mailNo }
                }
                if !detail.company.isEmpty { extraCompany = detail.company }
                if !parcel.isSigned, !detail.pickupCode.isEmpty { extraPickupCode = detail.pickupCode }
                if !detail.station.isEmpty { extraStation = detail.station }
                if effectiveMailNo.uppercased().hasPrefix("JD"),
                   let man = await JDClient.shared.courierDetail(mailNo: effectiveMailNo) {
                    extraCourierName = man.name
                    extraCourierPhone = man.phone
                }
                if !detail.nodes.isEmpty {
                    nodes = detail.nodes
                    error = nil
                    return
                }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                if effectiveMailNo.uppercased().hasPrefix("JD"),
                   let man = await JDClient.shared.courierDetail(mailNo: effectiveMailNo) {
                    extraCourierName = man.name
                    extraCourierPhone = man.phone
                }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
            // 若京东商城订单反查出顺丰运单且未拿到轨迹，直接用顺丰官网兜底。
            if effectiveMailNo.uppercased().hasPrefix("SF"), (try? SFClient.accountIdentity()) != nil {
                if let man = await SFClient.shared.courierDetail(mailNo: effectiveMailNo) {
                    extraCourierName = man.name
                    extraCourierPhone = man.phone
                }
                if let trace = try? await SFClient.shared.trace(mailNo: effectiveMailNo, force: force), !trace.isEmpty {
                    guard !Task.isCancelled else { return }
                    nodes = trace
                    error = nil
                    return
                }
            }
        }

        // 4. 拼多多订单页轨迹。
        if (source.contains("拼多多") || orderId.hasPrefix("pdd:")),
           orderId.hasPrefix("pdd:"), (try? PDDClient.accountIdentity()) != nil {
            triedDedicatedChannel = true
            do {
                let trace = try await PDDClient.shared.trace(orderId: orderId, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
        }

        // 5. 小米商城 / 华为商城订单详情轨迹。
        if (source.contains("小米") || orderId.hasPrefix("mi:")),
           orderId.hasPrefix("mi:"), (try? MiStoreClient.accountIdentity()) != nil {
            triedDedicatedChannel = true
            do {
                let trace = try await MiStoreClient.shared.trace(orderId: orderId, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
        }
        if (source.contains("华为") || orderId.hasPrefix("hw:")),
           orderId.hasPrefix("hw:"), (try? HWStoreClient.accountIdentity()) != nil {
            triedDedicatedChannel = true
            do {
                let trace = try await HWStoreClient.shared.trace(orderId: orderId, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
        }

        // 6. 圆通公开轨迹。
        if (source.contains("圆通") || effectiveMailNo.uppercased().hasPrefix("YT")), !effectiveMailNo.isEmpty {
            triedDedicatedChannel = true
            do {
                let trace = try await YTOClient.shared.trace(mailNo: effectiveMailNo, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                if self.error == nil {
                    self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
                }
            }
        }

        // 7. 菜鸟兜底：无运单号（如未发货订单或纯丰巢件）不调菜鸟；
        //    非菜鸟渠道在未登录淘宝时不覆写原有渠道错误，也不把正常空轨迹变成「未登录淘宝」。
        guard !effectiveMailNo.isEmpty else { return }
        let hasTaobao = await MtopClient.shared.accountIdentity() != nil
        let isCainiao = source.contains("菜鸟") || source.isEmpty
        guard isCainiao || hasTaobao else { return }
        do {
            let trace = try await MtopClient.shared.trace(mailNo: effectiveMailNo, force: force)
            guard !Task.isCancelled else { return }
            nodes = trace
            if !nodes.isEmpty { error = nil }
        } catch {
            guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            if nodes.isEmpty {
                let isAuthError: Bool
                if let e = error as? MtopError {
                    switch e {
                    case .noLogin, .sessionExpired: isAuthError = true
                    default: isAuthError = false
                    }
                } else {
                    isAuthError = false
                }
                if !(triedDedicatedChannel && !isCainiao && isAuthError) && self.error == nil {
                    self.error = (error as? MtopError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }
}

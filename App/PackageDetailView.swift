import SwiftUI
import UIKit

struct PackageDetailView: View {
    let parcel: ParcelItem
    @State private var nodes: [TraceNode] = []
    @State private var loading = true
    @State private var error: String?
    @State private var extraPickupCode = ""
    @State private var extraStation = ""
    @State private var extraStationAddress = ""

    private var displayPickupCode: String {
        parcel.pickupCode.isEmpty ? extraPickupCode : parcel.pickupCode
    }
    private var displayStation: String {
        parcel.station.isEmpty ? extraStation : parcel.station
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
                            if !parcel.company.isEmpty {
                                Text(parcel.company).font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let shop = parcel.shopName, !shop.isEmpty {
                                Label(shop, systemImage: "storefront").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack {
                        Text(parcel.mailNo).font(.subheadline.monospaced()).textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button {
                            UIPasteboard.general.string = parcel.mailNo
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("复制运单号")
                    }
                    if !parcel.route.isEmpty {
                        Label(parcel.route, systemImage: "arrow.left.arrow.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if parcel.isSigned, !parcel.signedDate.isEmpty {
                        Label("签收 · " + parcel.signedDate, systemImage: "clock")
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
                            if !displayStation.isEmpty { Text(displayStation).font(.caption) }
                        }
                        .foregroundStyle(.green)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.vertical, 5)
                .contextMenu { ParcelCopyMenu(parcel: parcel) }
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
                CopyableParcelField("驿站地址", value: (parcel.stationAddress?.isEmpty == false ? parcel.stationAddress : nil) ?? extraStationAddress)
                CopyableParcelField("驿站营业", value: parcel.officeTime)
                CopyableParcelField("详细地址", value: parcel.detailAddress)
                CopyableParcelField("快递员姓名", value: parcel.courierName ?? "")
                if !parcel.postmanMobile.isEmpty, let url = URL(string: "tel:\(parcel.postmanMobile)") {
                    LabeledContent("快递员电话") {
                        Link(parcel.postmanMobile, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制快递员电话", value: parcel.postmanMobile) }
                    }.font(.subheadline)
                }
                if !parcel.stationPhone.isEmpty, let url = URL(string: "tel:\(parcel.stationPhone)") {
                    LabeledContent("驿站电话") {
                        Link(parcel.stationPhone, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone) }
                    }.font(.subheadline)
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
        // 中通详情能补取件码/驿站，优先；失败再退菜鸟轨迹。
        if source.contains("中通") {
            do {
                let detail = try await ZTOClient.shared.detail(mailNo: parcel.mailNo, force: force)
                guard !Task.isCancelled else { return }
                extraPickupCode = detail.pickupCode
                extraStation = detail.station
                extraStationAddress = detail.stationAddress
                if !detail.nodes.isEmpty {
                    nodes = detail.nodes
                    return
                }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
            do {
                let trace = try await ZTOClient.shared.trace(mailNo: parcel.mailNo, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            }
        }
        if source.contains("圆通") {
            do {
                let trace = try await YTOClient.shared.trace(mailNo: parcel.mailNo, force: force)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty {
                    nodes = trace
                    error = nil
                    return
                }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
        do {
            let trace = try await MtopClient.shared.trace(mailNo: parcel.mailNo, force: force)
            guard !Task.isCancelled else { return }
            nodes = trace
            if !nodes.isEmpty { error = nil }
        } catch {
            guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            if nodes.isEmpty {
                self.error = (error as? MtopError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

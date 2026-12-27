import SwiftUI
import UIKit

enum ParcelAppearance {
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let muted = Color(uiColor: .tertiarySystemFill)

    static func statusColor(_ parcel: ParcelItem) -> Color {
        parcel.isSigned ? .secondary : (parcel.isArrived ? .green : .accentColor)
    }
    static func statusTitle(_ parcel: ParcelItem) -> String {
        if parcel.isSigned { return "已签收" }
        if parcel.isArrived { return "待取件" }
        return parcel.statusText.isEmpty ? "运输中" : parcel.statusText
    }
    static func statusIcon(_ parcel: ParcelItem) -> String {
        parcel.isSigned ? "checkmark.circle.fill" : (parcel.isArrived ? "shippingbox.fill" : "shippingbox")
    }
}

struct ParcelBadge: View {
    let title: String
    let color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
    }
}

struct ParcelSummaryRow: View {
    let parcel: ParcelItem
    var note: String = ""
    @AppStorage("compactParcelRows") private var compact = false

    private var title: String {
        parcel.title.isEmpty ? (parcel.company.isEmpty ? "快递包裹" : parcel.company + "包裹") : parcel.title
    }

    @ViewBuilder
    var body: some View {
        if compact && parcel.isSigned {
            compactRow
        } else {
            standardRow
        }
    }

    private var compactRow: some View {
        HStack(spacing: 9) {
            ParcelThumbnail(parcel: parcel, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([parcel.company, parcel.displayTrackingNumber].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                if !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(.orange).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
                .accessibilityLabel("已签收")
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var standardRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    status
                    Spacer(minLength: 8)
                    HStack(spacing: 4) { tagContents }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) {
                    status
                    HStack(spacing: 4) { tagContents }
                }
            }
            HStack(alignment: .top, spacing: 10) {
                ParcelThumbnail(parcel: parcel)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let shop = parcel.shopName, !shop.isEmpty {
                        metadata(shop, icon: "storefront")
                    }
                    if let sender = parcel.senderName, !sender.isEmpty {
                        metadata("寄件方："+sender, icon: "person")
                    }
                    Text([parcel.company, parcel.displayTrackingNumber].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if !note.isEmpty { metadata(note, icon: "note.text") }
            if !parcel.receiverDisplay.isEmpty { metadata(parcel.receiverDisplay, icon: "person.crop.circle") }
            if !parcel.station.isEmpty {
                let spot = (parcel.boxSpot?.isEmpty == false) ? " · \(parcel.boxSpot!)" : ""
                metadata(parcel.station + spot, icon: "mappin.and.ellipse")
            }
            if !parcel.route.isEmpty { metadata(parcel.route, icon: "arrow.left.arrow.right") }
            if parcel.isSigned, !parcel.signedSortKey.isEmpty {
                metadata("签收 · " + String(parcel.signedSortKey.prefix(16)), icon: "clock")
            } else if !parcel.time.isEmpty {
                metadata("更新 · " + String(parcel.time.prefix(16)), icon: "clock")
            }
            if !parcel.isSigned, !parcel.pickupCode.isEmpty {
                HStack {
                    Label("取件码", systemImage: "qrcode").font(.caption.weight(.semibold))
                    Spacer()
                    Text(parcel.pickupCode)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.green)
                .padding(10)
                .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            } else if !parcel.isSigned, parcel.codeHidden {
                Label("取件码见短信 / 菜鸟 App", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !parcel.latest.isEmpty && !parcel.isSigned {
                Text(parcel.latest).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var status: some View {
        Label(ParcelAppearance.statusTitle(parcel), systemImage: ParcelAppearance.statusIcon(parcel))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ParcelAppearance.statusColor(parcel))
    }

    @ViewBuilder
    private var tagContents: some View {
        if parcel.isFriend { ParcelBadge(title: "亲友件", color: .purple) }
        if !parcel.sourceDesc.isEmpty {
            ParcelBadge(title: parcel.sourceDesc == "末端非淘包裹" ? "非淘包裹" : parcel.sourceDesc, color: .accentColor)
        }
        if let source = parcel.carrierSource, source.contains("+") {
            ParcelBadge(title: source, color: .teal)
        }
        if parcel.isSentParcel == true { ParcelBadge(title: "寄件", color: .orange) }
    }

    private func metadata(_ text: String, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: icon).frame(width: 16).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

struct ParcelTraceRow: View {
    let node: TraceNode
    let isFirst: Bool
    let isLast: Bool
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .top) {
                if !isLast {
                    Rectangle().fill(Color.secondary.opacity(0.23))
                        .frame(width: 2)
                        .padding(.top, 18)
                }
                ZStack {
                    Circle().fill(isFirst ? Color.accentColor.opacity(0.16) : ParcelAppearance.muted)
                        .frame(width: 22, height: 22)
                    Circle().fill(isFirst ? Color.accentColor : Color.secondary)
                        .frame(width: 8, height: 8)
                }
            }
            .frame(width: 22)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                if isFirst {
                    Text("最新动态").font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                if !node.time.isEmpty {
                    Text(node.time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(node.text)
                    .font(.subheadline)
                    .foregroundStyle(isFirst ? Color.primary : Color.secondary)
                    .lineSpacing(3)
                    .lineLimit(expanded ? nil : (isFirst ? 5 : 3))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if node.text.count > 24 || node.text.contains("\n") {
                    Button {
                        expanded.toggle()
                    } label: {
                        Label(expanded ? "收起" : "展开全文", systemImage: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isLast ? 0 : 10)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
        .contextMenu {
            ParcelCopyButton(title: "复制物流轨迹", value: [node.time, node.text].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }
}

struct ParcelCopyButton: View {
    let title: String
    let value: String
    var body: some View {
        if !value.isEmpty {
            Button {
                UIPasteboard.general.string = value
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Label(title, systemImage: "doc.on.doc")
            }
        }
    }
}

struct ParcelCopyMenu: View {
    let parcel: ParcelItem
    var overrideMailNo: String = ""
    var overridePickupCode: String = ""
    var overrideStation: String = ""
    var overrideStationAddress: String = ""

    private var effectiveMailNo: String {
        parcel.mailNo.isEmpty ? overrideMailNo : parcel.mailNo
    }
    private var effectivePickupCode: String {
        parcel.pickupCode.isEmpty ? overridePickupCode : parcel.pickupCode
    }
    private var effectiveStation: String {
        parcel.station.isEmpty ? overrideStation : parcel.station
    }
    private var effectiveStationAddress: String {
        (parcel.stationAddress?.isEmpty == false ? parcel.stationAddress! : overrideStationAddress)
    }
    private var orderNumber: String {
        guard let oid = parcel.orderId, let idx = oid.firstIndex(of: ":") else { return "" }
        return String(oid[oid.index(after: idx)...])
    }

    var body: some View {
        ParcelCopyButton(title: "复制运单号", value: effectiveMailNo)
        if !parcel.isSigned {
            ParcelCopyButton(title: "复制取件码", value: effectivePickupCode)
        }
        ParcelCopyButton(title: "复制商品名称", value: parcel.title)
        ParcelCopyButton(title: "复制店铺名称", value: parcel.shopName ?? "")
        Menu("复制其他信息") {
            ParcelCopyButton(title: "复制订单号", value: orderNumber)
            ParcelCopyButton(title: "复制快递公司", value: parcel.company)
            ParcelCopyButton(title: "复制收件人", value: parcel.receiver)
            ParcelCopyButton(title: "复制收件号码", value: parcel.receiverPhone ?? "")
            ParcelCopyButton(title: "复制绑定备注", value: parcel.bindingRemark ?? "")
            ParcelCopyButton(title: "复制收件地址", value: parcel.detailAddress)
            ParcelCopyButton(title: "复制驿站地址", value: effectiveStationAddress)
            ParcelCopyButton(title: "复制快递员电话", value: parcel.postmanMobile)
            ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone)
            ParcelCopyButton(title: "复制物流信息", value: parcel.latest)
        }
        ParcelCopyButton(title: "复制包裹摘要", value: summary)
    }

    private var summary: String {
        var fields: [(String, String)] = [
            ("运单号", effectiveMailNo), ("订单号", orderNumber), ("快递公司", parcel.company), ("状态", parcel.statusText),
            ("商品", parcel.title), ("店铺", parcel.shopName ?? ""), ("寄件方", parcel.senderName ?? ""), ("来源", parcel.sourceDesc),
            ("收件人", parcel.receiver), ("收件号码", parcel.receiverPhone ?? ""),
            ("绑定备注", parcel.bindingRemark ?? ""), ("线路", parcel.route),
            ("收件地址", parcel.detailAddress), ("驿站", effectiveStation),
            ("格口", parcel.boxSpot ?? ""), ("驿站地址", effectiveStationAddress),
            ("快递员电话", parcel.postmanMobile), ("驿站电话", parcel.stationPhone), ("最新物流", parcel.latest)
        ]
        if !parcel.isSigned { fields.append(("取件码", effectivePickupCode)) }
        return fields.filter { !$0.1.isEmpty }.map { "\($0.0)：\($0.1)" }.joined(separator: "\n")
    }
}

struct CopyableParcelField: View {
    let title: String
    let value: String
    var monospaced: Bool

    init(_ title: String, value: String, monospaced: Bool = false) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        if !value.isEmpty {
            LabeledContent {
                Text(value)
                    .font(monospaced ? .subheadline.monospaced() : .subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .contextMenu { ParcelCopyButton(title: "复制" + title, value: value) }
            .accessibilityAction(named: Text("复制" + title)) {
                UIPasteboard.general.string = value
            }
        }
    }
}

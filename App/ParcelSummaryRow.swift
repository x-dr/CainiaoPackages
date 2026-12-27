import SwiftUI
import UIKit

struct ParcelBadge: View {
    let title: String
    let color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }
}

struct ParcelSummaryRow: View {
    let parcel: ParcelItem
    var note: String = ""
    var compact: Bool = false
    var showChevron: Bool = false
    var allowQuickCopy: Bool = true
    var onOpen: (() -> Void)? = nil
    var onCopied: ((String) -> Void)? = nil

    private var title: String {
        parcel.title.isEmpty ? (parcel.company.isEmpty ? "快递包裹" : parcel.company + "包裹") : parcel.title
    }

    private var stationLine: String {
        guard !parcel.station.isEmpty else { return "" }
        if let spot = parcel.boxSpot, !spot.isEmpty {
            return parcel.station + " · " + spot
        }
        return parcel.station
    }

    private var hasPickupCode: Bool {
        !parcel.isSigned && !parcel.pickupCode.isEmpty
    }

    private var hasPickupTicket: Bool {
        !parcel.isSigned && (!parcel.pickupCode.isEmpty || parcel.codeHidden)
    }

    private var displayTimestamp: String {
        let raw = parcel.isSigned ? parcel.signedSortKey : parcel.time
        return ParcelAppearance.shortTimestamp(raw)
    }

    private var sourceMetaText: String {
        var parts: [String] = []
        if !parcel.sourceDesc.isEmpty {
            parts.append(parcel.sourceDesc == "末端非淘包裹" ? "非淘" : parcel.sourceDesc)
        }
        if let carrier = parcel.carrierSource, carrier.contains("+") {
            parts.append(carrier)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    var body: some View {
        if compact && parcel.isSigned {
            if let onOpen {
                Button(action: onOpen) {
                    compactRow
                }
                .buttonStyle(ParcelListRowButtonStyle())
            } else {
                compactRow
            }
        } else {
            standardCardBody
        }
    }

    private var compactRow: some View {
        HStack(spacing: 11) {
            ParcelThumbnail(parcel: parcel, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text([parcel.company, parcel.displayTrackingNumber].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !displayTimestamp.isEmpty {
                        Text("· " + displayTimestamp)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                if !note.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "note.text")
                            .font(.caption2)
                            .accessibilityHidden(true)
                        Text(note).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(ParcelAppearance.statusAmber)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Color.secondary.opacity(0.65))
                .accessibilityLabel("已签收")
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var standardCardBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let onOpen {
                Button(action: onOpen) {
                    cardMainSections
                }
                .buttonStyle(ParcelListRowButtonStyle())
            } else {
                cardMainSections
            }

            if hasPickupCode {
                PickupCodePassView(
                    pickupCode: parcel.pickupCode,
                    stationLine: stationLine,
                    allowQuickCopy: allowQuickCopy,
                    onCopied: onCopied
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cardMainSections: some View {
        VStack(alignment: .leading, spacing: 11) {
            // 1. Clean Header Bar: Semantic Status + Quiet Metadata + Time
            HStack(alignment: .center, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: ParcelAppearance.statusIcon(parcel))
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                    Text(ParcelAppearance.statusTitle(parcel))
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(ParcelAppearance.statusColor(parcel))

                if parcel.isFriend {
                    inlineToneTag("亲友", color: ParcelAppearance.statusFriend)
                }
                if parcel.isSentParcel == true {
                    inlineToneTag("寄件", color: ParcelAppearance.statusAmber)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    if !sourceMetaText.isEmpty {
                        Text(sourceMetaText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !displayTimestamp.isEmpty {
                        Text(displayTimestamp)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    if showChevron {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }

            // 2. Core Identity: Thumbnail + Title + Shop/Sender + Carrier & Waybill
            HStack(alignment: .top, spacing: 12) {
                ParcelThumbnail(parcel: parcel, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if let shop = parcel.shopName, !shop.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "storefront")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            Text(shop)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else if let sender = parcel.senderName, !sender.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "person")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            Text("寄件方：" + sender)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    let carrierLine = [parcel.company, parcel.displayTrackingNumber]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    if !carrierLine.isEmpty {
                        Text(carrierLine)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }

            // 3. Concealed pickup code strip (when station hides code behind SMS)
            if !parcel.isSigned, parcel.pickupCode.isEmpty, parcel.codeHidden {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.caption)
                            .accessibilityHidden(true)
                        Text("已到站 · 取件码见短信或菜鸟 App")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(ParcelAppearance.statusAmber)
                    if !stationLine.isEmpty {
                        Text(stationLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ParcelAppearance.statusAmberSurface,
                    in: RoundedRectangle(cornerRadius: ParcelAppearance.innerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ParcelAppearance.innerRadius, style: .continuous)
                        .strokeBorder(ParcelAppearance.statusAmberBorder, lineWidth: 0.75)
                )
            }

            // 4. Personal Note Strip
            if !note.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.caption)
                        .foregroundStyle(ParcelAppearance.statusAmber)
                        .accessibilityHidden(true)
                    Text(note)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ParcelAppearance.statusAmberSurface,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
            }

            // 5. Latest Live Tracking Update (active parcels only)
            if !parcel.latest.isEmpty && !parcel.isSigned {
                Text(parcel.latest)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        ParcelAppearance.subtleInset,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            }

            // 6. Quiet Secondary Metadata
            let showStationFooter = !stationLine.isEmpty && !hasPickupTicket
            let hasSecondaryDetails = showStationFooter || !parcel.route.isEmpty || !parcel.receiverDisplay.isEmpty
            if hasSecondaryDetails {
                VStack(alignment: .leading, spacing: 4) {
                    if showStationFooter {
                        metadata(stationLine, icon: "mappin.and.ellipse")
                    }
                    if !parcel.route.isEmpty {
                        metadata(parcel.route, icon: "arrow.left.arrow.right")
                    }
                    if !parcel.receiverDisplay.isEmpty {
                        metadata(parcel.receiverDisplay, icon: "person.crop.circle")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func inlineToneTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func metadata(_ text: String, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}

/// 仅在有取件码的卡片上创建按压与复制状态，避免上百张已签收/在途卡片各自持有状态与动画环境。
private struct PickupCodePassView: View {
    let pickupCode: String
    let stationLine: String
    let allowQuickCopy: Bool
    var onCopied: ((String) -> Void)? = nil

    @State private var copiedCode = false
    @State private var copyResetTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if allowQuickCopy {
                Button {
                    copyPickupCode()
                } label: {
                    passContent
                }
                .buttonStyle(ParcelPressButtonStyle(scale: 0.985))
                .accessibilityLabel("复制取件码 \(pickupCode)")
                .accessibilityHint(stationLine.isEmpty ? "点按复制取件码" : "\(stationLine)，点按复制取件码")
            } else {
                passContent
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private var passContent: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "qrcode")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("取件码")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(ParcelAppearance.statusReady)

                Text(pickupCode)
                    .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                    .foregroundStyle(ParcelAppearance.statusReady)
                    .lineLimit(2)

                if !stationLine.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption2)
                            .accessibilityHidden(true)
                        Text(stationLine)
                            .font(.caption)
                            .lineLimit(2)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                }
            }
            Spacer(minLength: 4)
            if allowQuickCopy {
                HStack(spacing: 4) {
                    Image(systemName: copiedCode ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                    Text(copiedCode ? "已复制" : "复制")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(ParcelAppearance.statusReady)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ParcelAppearance.statusReady.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ParcelAppearance.statusReadySurface,
            in: RoundedRectangle(cornerRadius: ParcelAppearance.innerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ParcelAppearance.innerRadius, style: .continuous)
                .strokeBorder(ParcelAppearance.statusReadyBorder, lineWidth: 0.85)
        )
        .contentShape(Rectangle())
    }

    private func copyPickupCode() {
        guard !pickupCode.isEmpty else { return }
        UIPasteboard.general.string = pickupCode
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onCopied?("已复制取件码 \(pickupCode)")
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            copiedCode = true
        }
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    copiedCode = false
                }
            }
        }
    }
}

struct ParcelTraceRow: View {
    let node: TraceNode
    let isFirst: Bool
    let isLast: Bool
    var accent: Color = ParcelAppearance.brand
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Left vertical timeline rail
            VStack(spacing: 0) {
                ZStack {
                    if isFirst {
                        Circle()
                            .fill(accent.opacity(0.18))
                            .frame(width: 22, height: 22)
                        Circle()
                            .fill(accent)
                            .frame(width: 10, height: 10)
                    } else {
                        Circle()
                            .fill(ParcelAppearance.card)
                            .frame(width: 12, height: 12)
                        Circle()
                            .fill(Color.secondary.opacity(0.42))
                            .frame(width: 7, height: 7)
                    }
                }
                .frame(width: 22, height: 22)

                if !isLast {
                    Rectangle()
                        .fill(isFirst ? accent.opacity(0.32) : ParcelAppearance.divider)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 2)
                }
            }
            .frame(width: 22)
            .accessibilityHidden(true)

            // Right content column
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if isFirst {
                        Text("最新动态")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                    if !node.time.isEmpty {
                        Text(node.time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(node.text)
                    .font(isFirst ? .subheadline.weight(.medium) : .subheadline)
                    .foregroundStyle(isFirst ? Color.primary : Color.secondary)
                    .lineSpacing(3.5)
                    .lineLimit(expanded ? nil : (isFirst ? 5 : 3))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if node.text.count > 36 || node.text.contains("\n") {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            expanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(expanded ? "收起" : "展开全文")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ParcelAppearance.brand)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isLast ? 2 : 16)
        }
        .fixedSize(horizontal: false, vertical: true)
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
    var overrideRoute: String = ""
    var overrideConsignDate: String = ""
    var overrideSenderAddress: String = ""
    var overrideDetailAddress: String = ""
    var overrideFeeSummary: String = ""
    var overrideCourierPhone: String = ""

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
    private var effectiveRoute: String {
        parcel.route.isEmpty ? overrideRoute : parcel.route
    }
    private var effectiveConsignDate: String {
        parcel.consignDate.isEmpty ? overrideConsignDate : parcel.consignDate
    }
    private var effectiveDetailAddress: String {
        parcel.detailAddress.isEmpty ? overrideDetailAddress : parcel.detailAddress
    }
    private var effectiveCourierPhone: String {
        parcel.postmanMobile.isEmpty ? overrideCourierPhone : parcel.postmanMobile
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
            ParcelCopyButton(title: "复制寄件地址", value: overrideSenderAddress)
            ParcelCopyButton(title: "复制收件地址", value: effectiveDetailAddress)
            ParcelCopyButton(title: "复制驿站地址", value: effectiveStationAddress)
            ParcelCopyButton(title: "复制快递员电话", value: effectiveCourierPhone)
            ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone)
            ParcelCopyButton(title: "复制费用明细", value: overrideFeeSummary)
            ParcelCopyButton(title: "复制物流信息", value: parcel.latest)
        }
        ParcelCopyButton(title: "复制包裹摘要", value: summary)
    }

    private var summary: String {
        var fields: [(String, String)] = [
            ("运单号", effectiveMailNo), ("订单号", orderNumber), ("快递公司", parcel.company), ("状态", parcel.statusText),
            ("商品", parcel.title), ("店铺", parcel.shopName ?? ""), ("寄件方", parcel.senderName ?? ""), ("来源", parcel.sourceDesc),
            ("收件人", parcel.receiver), ("收件号码", parcel.receiverPhone ?? ""),
            ("绑定备注", parcel.bindingRemark ?? ""), ("线路", effectiveRoute), ("揽收时间", effectiveConsignDate),
            ("寄件地址", overrideSenderAddress), ("收件地址", effectiveDetailAddress), ("驿站", effectiveStation),
            ("格口", parcel.boxSpot ?? ""), ("驿站地址", effectiveStationAddress),
            ("费用明细", overrideFeeSummary),
            ("快递员电话", effectiveCourierPhone), ("驿站电话", parcel.stationPhone), ("最新物流", parcel.latest)
        ]
        if !parcel.isSigned { fields.append(("取件码", effectivePickupCode)) }
        return fields.filter { !$0.1.isEmpty }.map { "\($0.0)：\($0.1)" }.joined(separator: "\n")
    }
}

struct CopyableParcelField: View {
    let title: String
    let value: String
    var monospaced: Bool
    var onCopied: ((String) -> Void)? = nil

    init(_ title: String, value: String, monospaced: Bool = false, onCopied: ((String) -> Void)? = nil) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
        self.onCopied = onCopied
    }

    var body: some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(value)
                    .font(monospaced ? .subheadline.monospaced() : .subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu {
                Button {
                    UIPasteboard.general.string = value
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onCopied?("已复制" + title)
                } label: {
                    Label("复制" + title, systemImage: "doc.on.doc")
                }
            }
            .accessibilityAction(named: Text("复制" + title)) {
                UIPasteboard.general.string = value
                onCopied?("已复制" + title)
            }
        }
    }
}

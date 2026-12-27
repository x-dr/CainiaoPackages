import SwiftUI
import UIKit

struct PackageDetailView: View {
    let parcel: ParcelItem
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    @State private var extraRoute = ""
    @State private var extraConsignDate = ""
    @State private var extraSenderAddress = ""
    @State private var extraDetailAddress = ""
    @State private var extraFeeSummary = ""
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?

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
    private var displayTitle: String {
        parcel.title.isEmpty ? (displayCompany.isEmpty ? "快递包裹" : displayCompany + "包裹") : parcel.title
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
    private var displayRoute: String {
        parcel.route.isEmpty ? extraRoute : parcel.route
    }
    private var displayConsignDate: String {
        parcel.consignDate.isEmpty ? extraConsignDate : parcel.consignDate
    }
    private var displayDetailAddress: String {
        parcel.detailAddress.isEmpty ? extraDetailAddress : parcel.detailAddress
    }
    private var rawOrderNumber: String {
        guard let oid = parcel.orderId, let idx = oid.firstIndex(of: ":") else { return "" }
        return String(oid[oid.index(after: idx)...])
    }
    private var routeEndpoints: (String, String)? {
        let parts = displayRoute.components(separatedBy: "→").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }

    private func telURL(_ raw: String) -> URL? {
        let allowed = Set("0123456789+*#-")
        let cleaned = String(raw.filter { allowed.contains($0) })
        guard cleaned.count >= 5 else { return nil }
        return URL(string: "tel:\(cleaned)")
    }

    private func mapURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: "https://maps.apple.com/?q=\(raw)")
    }

    private var parcelInfoRows: [(title: String, value: String, monospaced: Bool)] {
        var rows: [(String, String, Bool)] = [
            ("店铺", parcel.shopName ?? "", false),
            ("订单号", rawOrderNumber, true),
            ("寄件方", parcel.senderName ?? "", false),
            ("收件人", parcel.receiver, false),
            ("绑定备注", parcel.bindingRemark ?? "", false),
            ("收件号码", parcel.receiverPhone ?? "", true),
            ("数据来源", parcel.carrierSource ?? "", false),
            ("电商来源", parcel.sourceDesc, false),
            ("件数", parcel.goodsNum > 0 ? "\(parcel.goodsNum)" : "", false),
            ("订单创建时间", parcel.orderCreatedAt ?? "", true),
            ("揽收时间", displayConsignDate, true),
            ("费用明细", extraFeeSummary, true)
        ]
        if !parcel.isSigned {
            rows.append(("预计送达", parcel.eta, true))
        }
        rows.append(("签收时间", parcel.signedDate, true))
        return rows.filter { !$0.1.isEmpty }
    }

    private var hasDeliveryInfo: Bool {
        !displayStation.isEmpty
            || !(parcel.boxSpot ?? "").isEmpty
            || !displayStationAddress.isEmpty
            || !parcel.officeTime.isEmpty
            || !extraSenderAddress.isEmpty
            || !displayDetailAddress.isEmpty
            || !displayCourierName.isEmpty
            || !displayPostmanMobile.isEmpty
            || !parcel.stationPhone.isEmpty
            || !parcel.coordinate.isEmpty
            || !(parcel.stationCoordinate ?? "").isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heroSummaryCard

                if !parcel.isSigned && (!displayPickupCode.isEmpty || parcel.codeHidden || !displayStation.isEmpty) {
                    pickupPassCard
                }

                quickActionsStrip

                timelineSection

                if !parcelInfoRows.isEmpty {
                    parcelInfoSection
                }

                if hasDeliveryInfo {
                    deliveryContactSection
                }
            }
            .padding(.horizontal, ParcelAppearance.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(ParcelAppearance.canvas.ignoresSafeArea())
        .navigationTitle("包裹详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ParcelCopyMenu(
                        parcel: parcel,
                        overrideMailNo: extraMailNo,
                        overridePickupCode: extraPickupCode,
                        overrideStation: extraStation,
                        overrideStationAddress: extraStationAddress,
                        overrideRoute: extraRoute,
                        overrideConsignDate: extraConsignDate,
                        overrideSenderAddress: extraSenderAddress,
                        overrideDetailAddress: extraDetailAddress,
                        overrideFeeSummary: extraFeeSummary,
                        overrideCourierPhone: extraCourierPhone
                    )
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("复制包裹信息")
            }
        }
        .refreshable {
            error = nil
            await loadTrace(force: true)
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                CopyToastBanner(message: toastMessage)
                    .padding(.bottom, 22)
                    .padding(.horizontal, 20)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .task {
            await loadTrace()
            loading = false
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
    }

    // MARK: - Hero Summary Card

    private var heroSummaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Status & Ownership Header
            HStack(spacing: 6) {
                ParcelBadge(
                    title: ParcelAppearance.statusTitle(parcel),
                    color: ParcelAppearance.statusColor(parcel),
                    symbol: ParcelAppearance.statusIcon(parcel)
                )
                Spacer(minLength: 6)
                if parcel.isFriend {
                    ParcelBadge(title: "亲友件", color: ParcelAppearance.statusFriend)
                }
                if parcel.isSentParcel == true {
                    ParcelBadge(title: "寄件", color: ParcelAppearance.statusAmber)
                }
            }

            // Product Identity
            HStack(alignment: .top, spacing: 13) {
                ParcelThumbnail(parcel: parcel, size: 66)
                VStack(alignment: .leading, spacing: 5) {
                    Text(displayTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !displayCompany.isEmpty {
                        Text(displayCompany)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if let shop = parcel.shopName, !shop.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "storefront")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            Text(shop)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            // Copyable Tracking Number Strip
            if !displayTrackingText.isEmpty {
                let copyValue = displayMailNo.isEmpty ? rawOrderNumber : displayMailNo
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayMailNo.isEmpty ? "订单号" : "运单号")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(displayTrackingText)
                            .font(.subheadline.weight(.semibold).monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if !copyValue.isEmpty {
                        InlineCopyButton(
                            value: copyValue,
                            label: "复制",
                            copiedLabel: "已复制",
                            accessibilityTitle: displayMailNo.isEmpty ? "复制订单号" : "复制运单号",
                            tint: ParcelAppearance.brand,
                            onCopied: { showToast(displayMailNo.isEmpty ? "已复制订单号" : "已复制运单号") }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Visual Route Bar
            if let (origin, destination) = routeEndpoints {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发出地").font(.caption2).foregroundStyle(.tertiary)
                        Text(origin)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 4) {
                        Circle().fill(ParcelAppearance.brand.opacity(0.45)).frame(width: 5, height: 5)
                        Rectangle().fill(ParcelAppearance.brand.opacity(0.35)).frame(height: 1.5).frame(maxWidth: 44)
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(ParcelAppearance.brand)
                    }
                    .accessibilityHidden(true)
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("目的地").font(.caption2).foregroundStyle(.tertiary)
                        Text(destination)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if !displayRoute.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(displayRoute)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Stage Progress Bar
            Divider().overlay(ParcelAppearance.divider)
            ParcelStageStepper(parcel: parcel)

            if parcel.isSigned, !parcel.signedSortKey.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text("签收时间：" + parcel.signedSortKey)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .parcelCard()
        .contextMenu {
            ParcelCopyMenu(
                parcel: parcel,
                overrideMailNo: extraMailNo,
                overridePickupCode: extraPickupCode,
                overrideStation: extraStation,
                overrideStationAddress: extraStationAddress,
                overrideRoute: extraRoute,
                overrideConsignDate: extraConsignDate,
                overrideSenderAddress: extraSenderAddress,
                overrideDetailAddress: extraDetailAddress,
                overrideFeeSummary: extraFeeSummary,
                overrideCourierPhone: extraCourierPhone
            )
        }
    }

    // MARK: - Pickup Pass Card

    private var pickupPassCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !displayPickupCode.isEmpty {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Image(systemName: "qrcode")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                            Text("取件码")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(ParcelAppearance.statusReady)

                        Text(displayPickupCode)
                            .font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                            .foregroundStyle(ParcelAppearance.statusReady)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    InlineCopyButton(
                        value: displayPickupCode,
                        label: "复制",
                        copiedLabel: "已复制",
                        accessibilityTitle: "复制取件码 \(displayPickupCode)",
                        tint: ParcelAppearance.statusReady,
                        onCopied: { showToast("已复制取件码 \(displayPickupCode)") }
                    )
                }
            } else if parcel.codeHidden {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(ParcelAppearance.statusAmber)
                        .accessibilityHidden(true)
                    Text("已到站 · 取件码见短信或菜鸟 App")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ParcelAppearance.statusAmber)
                }
            }

            if !displayStation.isEmpty || !parcel.officeTime.isEmpty {
                Divider().overlay(ParcelAppearance.statusReadyBorder)
                VStack(alignment: .leading, spacing: 5) {
                    if !displayStation.isEmpty {
                        let spot = (parcel.boxSpot?.isEmpty == false) ? " · \(parcel.boxSpot!)" : ""
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.caption)
                                .foregroundStyle(ParcelAppearance.statusReady)
                                .accessibilityHidden(true)
                            Text(displayStation + spot)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !displayStationAddress.isEmpty {
                        Text(displayStationAddress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 20)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !parcel.officeTime.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text("营业时间：" + parcel.officeTime)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 20)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .parcelCard(
            radius: ParcelAppearance.cardRadius,
            border: !displayPickupCode.isEmpty ? ParcelAppearance.statusReadyBorder : ParcelAppearance.statusAmberBorder,
            fill: !displayPickupCode.isEmpty ? ParcelAppearance.statusReadySurface : ParcelAppearance.statusAmberSurface
        )
    }

    // MARK: - Contextual Quick Actions

    @ViewBuilder
    private var quickActionsStrip: some View {
        let courierTel = telURL(displayPostmanMobile)
        let stationTel = telURL(parcel.stationPhone)
        let navMapURL = mapURL(parcel.stationCoordinate) ?? mapURL(parcel.coordinate)

        if courierTel != nil || stationTel != nil || navMapURL != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if let courierTel {
                        Link(destination: courierTel) {
                            quickActionPill(
                                title: displayCourierName.isEmpty ? "联系快递员" : "致电 \(displayCourierName)",
                                symbol: "phone.fill",
                                tint: ParcelAppearance.brand
                            )
                        }
                    }
                    if let stationTel {
                        Link(destination: stationTel) {
                            quickActionPill(title: "联系驿站", symbol: "phone.fill", tint: ParcelAppearance.statusReady)
                        }
                    }
                    if let navMapURL {
                        Link(destination: navMapURL) {
                            quickActionPill(
                                title: parcel.stationCoordinate != nil ? "驿站位置" : "查看位置",
                                symbol: "map",
                                tint: ParcelAppearance.statusAmber
                            )
                        }
                    }
                }
            }
        }
    }

    private func quickActionPill(title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .parcelCard(radius: 12, border: tint.opacity(0.24), fill: ParcelAppearance.card)
    }

    // MARK: - Logistics Timeline Section

    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ParcelSectionHeader(
                    title: "物流轨迹",
                    count: nodes.isEmpty ? nil : nodes.count,
                    symbol: "location.fill",
                    accent: ParcelAppearance.statusColor(parcel)
                )
                if !loading {
                    Button {
                        Task {
                            loading = true
                            error = nil
                            await loadTrace(force: true)
                            loading = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                            Text("刷新")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(ParcelAppearance.brand)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(ParcelAppearance.brandSoft, in: Capsule())
                        .frame(minHeight: 32)
                    }
                    .buttonStyle(ParcelPressButtonStyle(scale: 0.96))
                    .accessibilityLabel("刷新物流轨迹")
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在获取最新物流轨迹…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                } else if !nodes.isEmpty {
                    let accent = ParcelAppearance.statusColor(parcel)
                    ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                        ParcelTraceRow(
                            node: node,
                            isFirst: index == 0,
                            isLast: index == nodes.count - 1,
                            accent: accent == .secondary ? ParcelAppearance.brand : accent
                        )
                    }
                } else if let error {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(ParcelAppearance.statusDanger)
                                .accessibilityHidden(true)
                            Text("轨迹加载失败")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("重新加载") {
                            Task {
                                loading = true
                                self.error = nil
                                await loadTrace(force: true)
                                loading = false
                            }
                        }
                        .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                    }
                    .padding(.vertical, 4)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("暂无轨迹动态，可能尚未揽收或接口未返回")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .parcelCard()
        }
    }

    // MARK: - Parcel Info & Delivery Contact Cards

    private var parcelInfoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ParcelSectionHeader(title: "包裹信息", symbol: "doc.text", accent: .secondary)
            VStack(spacing: 0) {
                ForEach(Array(parcelInfoRows.enumerated()), id: \.offset) { index, row in
                    CopyableParcelField(row.title, value: row.value, monospaced: row.monospaced) {
                        showToast($0)
                    }
                    if index < parcelInfoRows.count - 1 {
                        Divider().overlay(ParcelAppearance.divider)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .parcelCard()
        }
    }

    private var deliveryContactSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ParcelSectionHeader(title: "配送与联系", symbol: "mappin.and.ellipse", accent: .secondary)
            VStack(spacing: 0) {
                let items = deliveryRowEntries
                ForEach(Array(items.enumerated()), id: \.offset) { index, entry in
                    switch entry {
                    case .field(let title, let value, let mono):
                        CopyableParcelField(title, value: value, monospaced: mono) { showToast($0) }
                    case .link(let title, let value, let url):
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(title)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            Link(value, destination: url)
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .foregroundStyle(ParcelAppearance.brand)
                                .multilineTextAlignment(.trailing)
                                .contextMenu {
                                    ParcelCopyButton(title: "复制" + title, value: value)
                                }
                        }
                        .padding(.vertical, 10)
                    }
                    if index < items.count - 1 {
                        Divider().overlay(ParcelAppearance.divider)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .parcelCard()
        }
    }

    private enum DeliveryEntry {
        case field(String, String, Bool)
        case link(String, String, URL)
    }

    private var deliveryRowEntries: [DeliveryEntry] {
        var entries: [DeliveryEntry] = []
        if !displayStation.isEmpty { entries.append(.field("驿站", displayStation, false)) }
        if let spot = parcel.boxSpot, !spot.isEmpty { entries.append(.field("格口位置", spot, false)) }
        if !displayStationAddress.isEmpty { entries.append(.field("驿站地址", displayStationAddress, false)) }
        if !parcel.officeTime.isEmpty { entries.append(.field("驿站营业", parcel.officeTime, false)) }
        if !extraSenderAddress.isEmpty { entries.append(.field("寄件地址", extraSenderAddress, false)) }
        if !displayDetailAddress.isEmpty {
            entries.append(.field(extraSenderAddress.isEmpty ? "详细地址" : "收件地址", displayDetailAddress, false))
        }
        if !displayCourierName.isEmpty { entries.append(.field("快递员姓名", displayCourierName, false)) }
        if !displayPostmanMobile.isEmpty {
            if let url = telURL(displayPostmanMobile) {
                entries.append(.link("快递员电话", displayPostmanMobile, url))
            } else {
                entries.append(.field("快递员电话", displayPostmanMobile, true))
            }
        }
        if !parcel.stationPhone.isEmpty {
            if let url = telURL(parcel.stationPhone) {
                entries.append(.link("驿站电话", parcel.stationPhone, url))
            } else {
                entries.append(.field("驿站电话", parcel.stationPhone, true))
            }
        }
        if !parcel.coordinate.isEmpty, let url = mapURL(parcel.coordinate) {
            entries.append(.link("订单关联坐标", parcel.coordinate, url))
        }
        if let coordinate = parcel.stationCoordinate, !coordinate.isEmpty, let url = mapURL(coordinate) {
            entries.append(.link("驿站坐标", coordinate, url))
        }
        return entries
    }

    private func showToast(_ message: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            toastMessage = message
        }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }

    private func applySFDetail(_ detail: SFWaybillDetail) {
        if !detail.route.isEmpty { extraRoute = detail.route }
        if !detail.consignedAt.isEmpty { extraConsignDate = detail.consignedAt }
        if !detail.consignorAddress.isEmpty { extraSenderAddress = detail.consignorAddress }
        if !detail.addresseeAddress.isEmpty { extraDetailAddress = detail.addresseeAddress }
        if !detail.pickupAddress.isEmpty && extraStationAddress.isEmpty {
            extraStationAddress = detail.pickupAddress
        }
        if !detail.feeSummary.isEmpty { extraFeeSummary = detail.feeSummary }
        if !detail.courierName.isEmpty { extraCourierName = detail.courierName }
        if !detail.courierPhone.isEmpty { extraCourierPhone = detail.courierPhone }
    }

    // MARK: - Multi-channel Trace Loading (Logic Preserved Verbatim)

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

        // 2. 顺丰：并行查官网运单详情（地址/揽收时间/费用/派件员）与物流轨迹。
        let isSFParcel = source.contains("顺丰")
            || effectiveMailNo.uppercased().hasPrefix("SF")
            || parcel.company.contains("顺丰")
            || parcel.carrierCode?.uppercased() == "SF"
        if isSFParcel, !effectiveMailNo.isEmpty, (try? SFClient.accountIdentity()) != nil {
            triedDedicatedChannel = true
            async let sfDetailTask = SFClient.shared.waybillDetail(mailNo: effectiveMailNo, force: force)
            var sfTraceNodes: [TraceNode] = []
            do {
                sfTraceNodes = try await SFClient.shared.trace(mailNo: effectiveMailNo, force: force)
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
            }
            let sfDetail = await sfDetailTask
            guard !Task.isCancelled else { return }
            if let sfDetail { applySFDetail(sfDetail) }
            if !sfTraceNodes.isEmpty {
                nodes = sfTraceNodes
                error = nil
                return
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
                async let sfDetailTask = SFClient.shared.waybillDetail(mailNo: effectiveMailNo, force: force)
                let sfTrace = try? await SFClient.shared.trace(mailNo: effectiveMailNo, force: force)
                let sfDetail = await sfDetailTask
                guard !Task.isCancelled else { return }
                if let sfDetail { applySFDetail(sfDetail) }
                if let sfTrace, !sfTrace.isEmpty {
                    nodes = sfTrace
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

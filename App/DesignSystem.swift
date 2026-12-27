import SwiftUI
import UIKit

// MARK: - Design Tokens (Light & Dark Adaptive, WCAG AA >= 4.5:1)

enum ParcelAppearance {
    /// Dynamic helper backed by UIColor traits (100% iOS 16+ compatible).
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            let alpha = traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }

    // Surfaces
    static let canvas = dynamic(light: 0xF3F6F8, dark: 0x0B0F13)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x151B22)
    static let elevatedSurface = dynamic(light: 0xFFFFFF, dark: 0x1B232C)
    static let muted = dynamic(light: 0xEBF0F4, dark: 0x1F2730)
    static let subtleInset = dynamic(light: 0xF6F8FA, dark: 0x10151B)
    static let cardBorder = dynamic(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.09)
    static let divider = dynamic(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.09)
    static let headerBar = dynamic(light: 0xF3F6F8, dark: 0x0B0F13, lightAlpha: 0.94, darkAlpha: 0.94)

    // Brand Palette (Harmonized with App Icon: Jade Teal + Warm Apricot)
    static let brand = dynamic(light: 0x0A7B77, dark: 0x2DC4BD)
    static let brandButton = dynamic(light: 0x0A7B77, dark: 0x0D807B)
    static let brandSoft = dynamic(light: 0x0A7B77, dark: 0x2DC4BD, lightAlpha: 0.11, darkAlpha: 0.16)
    static let brandBorder = dynamic(light: 0x0A7B77, dark: 0x2DC4BD, lightAlpha: 0.28, darkAlpha: 0.35)

    // Semantic Status Colors (Verified >= 4.5:1 on cards in both modes)
    static let statusReady = dynamic(light: 0x0B7A4B, dark: 0x34D399)
    static let statusReadySurface = dynamic(light: 0xECFDF5, dark: 0x0E2920)
    static let statusReadyBorder = dynamic(light: 0x0B7A4B, dark: 0x34D399, lightAlpha: 0.24, darkAlpha: 0.28)

    static let statusTransit = brand
    static let statusAmber = dynamic(light: 0xC2570A, dark: 0xFB923C)
    static let statusAmberSurface = dynamic(light: 0xFFF7ED, dark: 0x2B1B0F)
    static let statusAmberBorder = dynamic(light: 0xC2570A, dark: 0xFB923C, lightAlpha: 0.24, darkAlpha: 0.28)

    static let statusFriend = dynamic(light: 0x6D42C7, dark: 0xA78BFA)
    static let statusDanger = dynamic(light: 0xC81E1E, dark: 0xF87171)
    static let statusDangerSurface = dynamic(light: 0xFEF2F2, dark: 0x2C1417)

    // Spacing & Radii
    static let cardRadius: CGFloat = 16
    static let innerRadius: CGFloat = 12
    static let chipRadius: CGFloat = 10
    static let screenPadding: CGFloat = 16

    static func statusColor(_ parcel: ParcelItem) -> Color {
        if parcel.isSigned { return .secondary }
        if parcel.isArrived { return statusReady }
        return statusTransit
    }

    static func statusTitle(_ parcel: ParcelItem) -> String {
        if parcel.isSigned { return "已签收" }
        if parcel.isArrived { return "待取件" }
        return parcel.statusText.isEmpty ? "运输中" : parcel.statusText
    }

    static func statusIcon(_ parcel: ParcelItem) -> String {
        if parcel.isSigned { return "checkmark.circle.fill" }
        if parcel.isArrived { return "archivebox.fill" }
        if parcel.statusCode.uppercased() == "DELIVERING" || parcel.status.contains("派送") {
            return "paperplane.fill"
        }
        return "shippingbox.fill"
    }

    /// 4-stage delivery progress (0 = 待发货/揽收, 1 = 运输中, 2 = 派送中/待取件, 3 = 已签收).
    static func progressStage(_ parcel: ParcelItem) -> Int {
        if parcel.isSigned { return 3 }
        let code = parcel.statusCode.uppercased()
        if parcel.isArrived || code == "DELIVERING"
            || parcel.status.contains("派送") || parcel.status.contains("派件") {
            return 2
        }
        if ["WAIT_SEND", "WAIT_CONSIGN", "WAIT_DELIVERY", "CREATED"].contains(code)
            || ["待发货", "待揽收", "等待发货", "等待揽收"].contains(parcel.status) {
            return 0
        }
        return 1
    }

    private static let channelCainiao = dynamic(light: 0xD95B00, dark: 0xFB923C)
    private static let channelJD = dynamic(light: 0xC81E1E, dark: 0xF87171)
    private static let channelPDD = dynamic(light: 0xC71D4E, dark: 0xFB7185)
    private static let channelSF = dynamic(light: 0x1F2937, dark: 0xE2E8F0)
    private static let channelFC = dynamic(light: 0x0B7A4B, dark: 0x34D399)
    private static let channelZTO = dynamic(light: 0x1D63D8, dark: 0x60A5FA)
    private static let channelYTO = dynamic(light: 0x6D42C7, dark: 0xA78BFA)
    private static let channelMi = dynamic(light: 0xCC5200, dark: 0xFB923C)
    private static let channelHW = dynamic(light: 0xB91C1C, dark: 0xF87171)

    static func channelColor(_ channel: PackageStore.Channel) -> Color {
        switch channel {
        case .cainiao: return channelCainiao
        case .jd: return channelJD
        case .pdd: return channelPDD
        case .sf: return channelSF
        case .fc: return channelFC
        case .zto: return channelZTO
        case .yto: return channelYTO
        case .mi: return channelMi
        case .hw: return channelHW
        }
    }

    static func channelSymbol(_ channel: PackageStore.Channel) -> String {
        switch channel {
        case .cainiao: return "bag.fill"
        case .jd: return "cart.fill"
        case .pdd: return "tag.fill"
        case .sf: return "hare.fill"
        case .fc: return "archivebox.fill"
        case .zto: return "shippingbox.fill"
        case .yto: return "paperplane.fill"
        case .mi: return "iphone"
        case .hw: return "laptopcomputer"
        }
    }

    /// Clean compact display timestamp (strips seconds and current year when appropriate).
    static func shortTimestamp(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let prefix16 = String(trimmed.prefix(16))
        if prefix16.count >= 16, prefix16.dropFirst(4).first == "-" {
            return String(prefix16.dropFirst(5))
        }
        return prefix16
    }
}

// MARK: - Surface & Interaction Modifiers

struct ParcelSurfaceCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var radius: CGFloat = ParcelAppearance.cardRadius
    var borderColor: Color = ParcelAppearance.cardBorder
    var fillColor: Color = ParcelAppearance.card
    var elevated: Bool = true

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if elevated && colorScheme == .light {
                    // 仅对纯色圆角背景形状投射轻量阴影，避免 CoreAnimation 对整张卡片子树离屏渲染。
                    shape
                        .fill(fillColor)
                        .shadow(color: Color.black.opacity(0.035), radius: 5, x: 0, y: 2)
                } else {
                    shape.fill(fillColor)
                }
            }
            .overlay {
                shape.strokeBorder(borderColor, lineWidth: colorScheme == .dark ? 0.8 : 0.75)
            }
    }
}

extension View {
    func parcelCard(
        radius: CGFloat = ParcelAppearance.cardRadius,
        border: Color = ParcelAppearance.cardBorder,
        fill: Color = ParcelAppearance.card,
        elevated: Bool = true
    ) -> some View {
        modifier(ParcelSurfaceCard(radius: radius, borderColor: border, fillColor: fill, elevated: elevated))
    }
}

/// 滚动列表卡片专用轻量按压样式：避免每个列表行都挂缩放动画层造成滑动掉帧。
struct ParcelListRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1.0)
    }
}

/// Tactile press feedback without layout shifts; honors Reduce Motion.
struct ParcelPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.985

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Primary full-width CTA button style meeting >= 48pt height and >= 4.5:1 contrast.
struct ParcelPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tint: Color = ParcelAppearance.brandButton

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 48)
            .padding(.horizontal, 16)
            .background(
                tint.opacity(isEnabled ? (configuration.isPressed ? 0.84 : 1.0) : 0.38),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Secondary tonal button style meeting >= 44pt height.
struct ParcelTonalButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var tint: Color = ParcelAppearance.brand

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? tint : Color.secondary)
            .frame(minHeight: 44)
            .padding(.horizontal, 14)
            .background(
                (isEnabled ? tint.opacity(configuration.isPressed ? 0.20 : 0.12) : ParcelAppearance.muted),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
    }
}

// MARK: - Shared UI Components

/// Clean inline copy button with tactile haptic and brief visual checkmark confirmation.
struct InlineCopyButton: View {
    let value: String
    var label: String = "复制"
    var copiedLabel: String = "已复制"
    var accessibilityTitle: String? = nil
    var tint: Color = ParcelAppearance.brand
    var compact: Bool = false
    var onCopied: (() -> Void)? = nil

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            guard !value.isEmpty else { return }
            UIPasteboard.general.string = value
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onCopied?()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                copied = true
            }
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        copied = false
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                if !compact || copied {
                    Text(copied ? copiedLabel : label)
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(copied ? ParcelAppearance.statusReady : tint)
            .padding(.horizontal, compact && !copied ? 10 : 12)
            .padding(.vertical, compact ? 7 : 8)
            .background(
                (copied ? ParcelAppearance.statusReady : tint).opacity(0.12),
                in: Capsule()
            )
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ParcelPressButtonStyle(scale: 0.96))
        .accessibilityLabel(accessibilityTitle ?? (copied ? copiedLabel : label))
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }
}

/// Floating subtle toast banner for clipboard / quick-action confirmations.
struct CopyToastBanner: View {
    let message: String
    var symbol: String = "checkmark.circle.fill"

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ParcelAppearance.statusReady)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThickMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(ParcelAppearance.cardBorder, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 6)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Clean section header used across custom ScrollView card screens.
struct ParcelSectionHeader: View {
    let title: String
    var count: Int? = nil
    var symbol: String? = nil
    var accent: Color = .secondary

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            if let count {
                Text("\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(ParcelAppearance.muted, in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

/// Native iOS 16+ wrapping flow layout for filter pills and compact tags.
struct ParcelFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        let childProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        for view in subviews {
            let size = view.sizeThatFits(childProposal)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width
            totalWidth = max(totalWidth, x)
            x += spacing
        }
        return CGSize(width: min(maxWidth, totalWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            view.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

/// Reusable 4-stage visual progress bar for PackageDetailView.
struct ParcelStageStepper: View {
    let parcel: ParcelItem
    private let stages = ["已揽收", "运输中", "待取/派送", "已签收"]

    var body: some View {
        let current = ParcelAppearance.progressStage(parcel)
        let activeColor = ParcelAppearance.statusColor(parcel)
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(0..<stages.count, id: \.self) { idx in
                    let reached = idx <= current
                    let isCurrent = idx == current
                    ZStack {
                        if isCurrent {
                            Circle()
                                .fill(activeColor.opacity(0.18))
                                .frame(width: 20, height: 20)
                        }
                        Circle()
                            .fill(reached ? activeColor : ParcelAppearance.muted)
                            .frame(width: isCurrent ? 10 : 8, height: isCurrent ? 10 : 8)
                    }
                    .frame(width: 20, height: 20)

                    if idx < stages.count - 1 {
                        Rectangle()
                            .fill(idx < current ? activeColor : ParcelAppearance.muted)
                            .frame(height: 2.5)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            HStack {
                ForEach(0..<stages.count, id: \.self) { idx in
                    let isCurrent = idx == current
                    let label = (idx == 2 && parcel.isArrived && !parcel.isSigned) ? "待取件" : stages[idx]
                    Text(label)
                        .font(.caption2.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? activeColor : (idx < current ? Color.primary : Color.secondary))
                        .frame(maxWidth: .infinity, alignment: idx == 0 ? .leading : (idx == stages.count - 1 ? .trailing : .center))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("物流进度：\(ParcelAppearance.statusTitle(parcel))")
    }
}

/// Unified empty / status feedback card.
struct ParcelEmptyCard: View {
    let symbol: String
    let title: String
    let message: String
    var tint: Color = ParcelAppearance.brand
    var actionTitle: String? = nil
    var actionSymbol: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.12))
                    .frame(width: 60, height: 60)
                Image(systemName: symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 6) {
                        if let actionSymbol {
                            Image(systemName: actionSymbol)
                        }
                        Text(actionTitle)
                    }
                }
                .buttonStyle(ParcelPrimaryButtonStyle(tint: ParcelAppearance.brandButton))
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .parcelCard()
    }
}

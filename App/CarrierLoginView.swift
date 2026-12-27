import SwiftUI
import UIKit
import WebKit

/// 手机号/验证码输入规范化：iOS 自动填充会把手机号格式化成
/// 带空格的 3-4-4 分组，粘贴也可能带 +86 前缀。
/// 统一只保留数字并去掉 86/0086 前缀，校验与请求都用纯 11 位。
enum PhoneInput {
    static func normalizePhone(_ raw: String) -> String {
        var digits = raw.filter { $0.isNumber }
        if digits.hasPrefix("0086"), digits.count > 11 {
            digits = String(digits.dropFirst(4))
        } else if digits.hasPrefix("86"), digits.count > 11 {
            digits = String(digits.dropFirst(2))
        }
        return String(digits.prefix(11))
    }

    static func digitsOnly(_ raw: String, limit: Int) -> String {
        String(raw.filter { $0.isNumber }.prefix(limit))
    }

    /// 输入框绑定：写入时即规范化，空格/前缀进不来。
    static func phoneBinding(_ value: Binding<String>) -> Binding<String> {
        Binding(get: { value.wrappedValue },
                set: { value.wrappedValue = normalizePhone($0) })
    }

    static func digitsBinding(_ value: Binding<String>, limit: Int) -> Binding<String> {
        Binding(get: { value.wrappedValue },
                set: { value.wrappedValue = digitsOnly($0, limit: limit) })
    }
}

/// 统一分发各渠道的登录弹窗（供账号管理页和首页直接重登共用）。
struct ChannelLoginSheet: View {
    let channel: PackageStore.Channel
    let onDone: () -> Void

    var body: some View {
        switch channel {
        case .cainiao:
            LoginView(onDone: onDone)
        case .sf:
            PlatformWebLoginView(
                title: "登录顺丰",
                hint: "在顺丰官网完成登录并看到首页/运单页后，点右上角「登录完成」。",
                initialURL: "https://www.sf-express.com/mobile/cn/sc/login",
                onHarvest: { cookies in try await SFClient.shared.saveLogin(cookies: cookies) },
                onDone: onDone
            )
        case .jd:
            PlatformWebLoginView(
                title: "登录京东",
                hint: "在京东官网完成登录并看到订单列表后，点右上角「登录完成」。",
                initialURL: "https://trade.m.jd.com/order/orderlist_jdm.shtml?orderType=all&source=m_outer_jx_order",
                onHarvest: { cookies in try await JDClient.shared.saveLogin(cookies: cookies) },
                onDone: onDone
            )
        case .pdd:
            PDDLoginView(onDone: onDone)
        case .fc:
            FCLoginView(onDone: onDone)
        case .zto:
            ZTOLoginView(onDone: onDone)
        case .yto:
            YTOLoginView(onDone: onDone)
        case .mi:
            PlatformWebLoginView(
                title: "登录小米商城",
                hint: "在小米商城完成登录并看到订单列表后，点右上角「登录完成」。",
                initialURL: "https://m.mi.com/order/list",
                onHarvest: { cookies in try await MiStoreClient.shared.saveLogin(cookies: cookies) },
                onDone: onDone
            )
        case .hw:
            PlatformWebLoginView(
                title: "登录华为商城",
                hint: "在华为商城完成登录并看到订单列表后，点右上角「登录完成」。",
                initialURL: "https://m.vmall.com/member/order",
                onHarvest: { cookies in try await HWStoreClient.shared.saveLogin(cookies: cookies) },
                onDone: onDone
            )
        }
    }
}

/// Independent multi-platform accounts; only a completed sync verifies a session.
struct AccountsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PackageStore
    @State private var activeLogin: PackageStore.Channel?
    @State private var logoutTarget: PackageStore.Channel?
    @State private var confirmLogout = false
    @State private var logoutError: String?
    @AppStorage("compactParcelRows") private var compactParcelRows = false
    @AppStorage("groupPickupByStation") private var groupPickupByStation = false

    private var connectedCount: Int {
        store.accountStates.values.filter { $0.hasCredentials }.count
    }

    private var canSyncAny: Bool {
        store.accountStates.values.contains(where: { $0.canSync })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    syncOverviewCard

                    VStack(alignment: .leading, spacing: 10) {
                        ParcelSectionHeader(title: "电商平台", count: 5, symbol: "bag.fill", accent: ParcelAppearance.brand)
                        VStack(alignment: .leading, spacing: 0) {
                            accountRow(.cainiao, title: "淘宝 / 菜鸟", subtitle: "收件 · 亲友件 · 取件码", phone: "")
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.jd, title: "京东", subtitle: "京东快递 · 订单 · 取件码", phone: "")
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.pdd, title: "拼多多", subtitle: "订单 · 多多驿站取件码", phone: "")
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.mi, title: "小米商城", subtitle: "官方商城订单 · 补全商品名图", phone: "")
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.hw, title: "华为商城", subtitle: "官方商城订单 · 补全商品名图", phone: "")
                        }
                        .parcelCard()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        ParcelSectionHeader(title: "快递与驿站", count: 4, symbol: "shippingbox.fill", accent: ParcelAppearance.statusReady)
                        VStack(alignment: .leading, spacing: 0) {
                            accountRow(.sf, title: "顺丰速运", subtitle: "近 60 件我收运单 · 实时轨迹", phone: "")
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.fc, title: "丰巢", subtitle: "快递柜待取件 · 取件码与格口", phone: FCClient.phone)
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.zto, title: "中通快递", subtitle: "收件 · 寄件 · 亲友件", phone: ZTOClient.phone)
                            Divider().overlay(ParcelAppearance.divider).padding(.leading, 68)
                            accountRow(.yto, title: "圆通速递", subtitle: "收件 · 寄件", phone: YTOClient.phone)
                        }
                        .parcelCard()
                    }

                    preferencesCard
                    privacyCard
                }
                .padding(ParcelAppearance.screenPadding)
                .padding(.bottom, 16)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("账号管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task { await store.reloadAccountStates() }
            .sheet(item: $activeLogin) { channel in
                ChannelLoginSheet(channel: channel) { changed(channel) }
            }
            .alert("退出登录？", isPresented: $confirmLogout) {
                Button("取消", role: .cancel) { logoutTarget = nil }
                Button("退出登录", role: .destructive) {
                    guard let target = logoutTarget else { return }
                    logoutTarget = nil
                    Task {
                        do {
                            switch target {
                            case .cainiao: await MtopClient.shared.logout()
                            case .jd: try await JDClient.shared.logout()
                            case .pdd: try await PDDClient.shared.logout()
                            case .sf: try await SFClient.shared.logout()
                            case .fc: try await FCClient.shared.logout()
                            case .zto: try await ZTOClient.shared.logout()
                            case .yto: try await YTOClient.shared.logout()
                            case .mi: try await MiStoreClient.shared.logout()
                            case .hw: try await HWStoreClient.shared.logout()
                            }
                            await store.accountDidChange(target)
                        } catch { logoutError = error.localizedDescription }
                    }
                }
            } message: {
                Text("退出后将停止同步\(logoutTarget?.title ?? "")账号，并清除该账号的本地包裹缓存。")
            }
            .alert("退出失败", isPresented: Binding(get: { logoutError != nil }, set: { if !$0 { logoutError = nil } })) {
                Button("确定", role: .cancel) { logoutError = nil }
            } message: { Text(logoutError ?? "") }
        }
    }

    // MARK: - Overview, Preferences & Privacy Cards

    private var syncOverviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("已连接 \(connectedCount) / \(PackageStore.Channel.allCases.count) 个渠道")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text("各平台独立管理，按运单号、订单号与取件码自动合并去重。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }

            // Clean progress bar showing connected ratio
            GeometryReader { geo in
                let ratio = CGFloat(connectedCount) / CGFloat(max(PackageStore.Channel.allCases.count, 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(ParcelAppearance.muted)
                    Capsule()
                        .fill(ParcelAppearance.brand)
                        .frame(width: max(connectedCount > 0 ? 10 : 0, geo.size.width * ratio))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)

            if !store.expiredChannels.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(ParcelAppearance.statusAmber)
                        .accessibilityHidden(true)
                    Text("\(store.expiredChannels.map(\.title).joined(separator: "、"))登录已过期，请重新登录恢复同步。")
                        .font(.caption)
                        .foregroundStyle(ParcelAppearance.statusAmber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ParcelAppearance.statusAmberSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let last = store.lastUpdated {
                HStack(spacing: 5) {
                    Image(systemName: "clock")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text("最近同步：" + last.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if canSyncAny {
                HStack(spacing: 10) {
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isLoading {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text(store.isLoading ? "同步中…" : "同步全部账号")
                        }
                    }
                    .buttonStyle(ParcelPrimaryButtonStyle())
                    .disabled(store.isLoading)

                    Button {
                        Task { await store.refresh(full: true) }
                    } label: {
                        Text("180 天")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ParcelAppearance.brand)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .background(ParcelAppearance.brandSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(ParcelPressButtonStyle(scale: 0.97))
                    .disabled(store.isLoading)
                    .accessibilityLabel("完整同步 180 天")
                }
            }
        }
        .padding(16)
        .parcelCard()
    }

    private var preferencesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ParcelSectionHeader(title: "浏览偏好", symbol: "slider.horizontal.3", accent: .secondary)
            VStack(alignment: .leading, spacing: 0) {
                Toggle(isOn: $compactParcelRows) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("紧凑显示已签收包裹")
                            .font(.subheadline.weight(.medium))
                        Text("折叠已签收详情，列表一屏可浏览更多记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 10)

                Divider().overlay(ParcelAppearance.divider)

                Toggle(isOn: $groupPickupByStation) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("待取件按驿站分组")
                            .font(.subheadline.weight(.medium))
                        Text("将同一菜鸟驿站或快递柜的待取包裹归为一组")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 10)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .parcelCard()
        }
    }

    private var privacyCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(ParcelAppearance.brand)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("本地隐私保护")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("各平台凭据仅保存在本机 Keychain（淘宝保存在本机 WebKit），仅向对应官方域名发送。待验证不代表已登录；同步失败不会自动清除凭据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .parcelCard()
    }

    // MARK: - Account Row

    private func changed(_ channel: PackageStore.Channel) {
        Task { await store.accountDidChange(channel) }
    }

    private func requestLogout(_ channel: PackageStore.Channel) {
        logoutTarget = channel
        confirmLogout = true
    }

    private func statusColor(_ state: AccountSyncState) -> Color {
        switch state {
        case .verified: return ParcelAppearance.statusReady
        case .expired: return ParcelAppearance.statusAmber
        case .failed: return ParcelAppearance.statusDanger
        case .saved: return ParcelAppearance.brand
        case .notLoggedIn: return .secondary
        }
    }

    private func statusSymbol(_ state: AccountSyncState) -> String {
        switch state {
        case .verified: return "checkmark.circle.fill"
        case .expired: return "exclamationmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .saved: return "clock.fill"
        case .notLoggedIn: return "circle"
        }
    }

    private func accountRow(_ channel: PackageStore.Channel, title: String, subtitle: String, phone: String) -> some View {
        let state = store.accountStates[channel]
        let color = ParcelAppearance.channelColor(channel)
        let symbol = ParcelAppearance.channelSymbol(channel)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 42, height: 42)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let state, state != .notLoggedIn {
                            HStack(spacing: 3) {
                                Image(systemName: statusSymbol(state))
                                    .font(.caption2)
                                    .accessibilityHidden(true)
                                Text(state.title)
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(statusColor(state))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(statusColor(state).opacity(0.12), in: Capsule())
                        }
                    }

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if state?.hasCredentials == true {
                        HStack(spacing: 8) {
                            if phone.count >= 7 {
                                Text(String(phone.prefix(3)) + "****" + String(phone.suffix(4)))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let date = store.lastSync(channel) {
                                Text("同步 " + date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                // Clean, uncluttered action controls
                if let state {
                    if !state.hasCredentials {
                        Button("登录") { activeLogin = channel }
                            .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                    } else if state == .expired {
                        HStack(spacing: 6) {
                            Button("重登") { activeLogin = channel }
                                .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.statusAmber))
                            Menu {
                                Button("重新登录") { activeLogin = channel }
                                Button("退出登录", role: .destructive) { requestLogout(channel) }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("\(title)更多账号操作")
                        }
                    } else {
                        HStack(spacing: 4) {
                            if state.canSync {
                                Button {
                                    Task { await store.refresh(channel: channel) }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(store.isLoading ? Color.secondary : ParcelAppearance.brand)
                                        .frame(width: 40, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("仅同步" + channel.title)
                                .disabled(store.isLoading)
                            }
                            Menu {
                                if state.canSync {
                                    Button {
                                        Task { await store.refresh(channel: channel) }
                                    } label: { Label("立即同步", systemImage: "arrow.clockwise") }
                                        .disabled(store.isLoading)
                                }
                                Button {
                                    activeLogin = channel
                                } label: { Label("重新登录", systemImage: "arrow.right.circle") }
                                Button(role: .destructive) {
                                    requestLogout(channel)
                                } label: { Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right") }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("\(title)账号选项")
                        }
                    }
                } else {
                    ProgressView()
                        .accessibilityLabel("检查本机凭据")
                }
            }

            if state == .expired {
                Text("登录已失效，同步已暂停。重新登录即可恢复。")
                    .font(.caption)
                    .foregroundStyle(ParcelAppearance.statusAmber)
                    .padding(.leading, 54)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

// MARK: - 通用隔离 WebView 登录（顺丰 / 京东 / 拼多多 / 小米 / 华为）

@MainActor
private final class EphemeralWebBox: NSObject, ObservableObject, WKNavigationDelegate {
    weak var webView: WKWebView?

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        if scheme.isEmpty || ["http", "https", "about", "data", "blob"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }
}

private struct EphemeralWebView: UIViewRepresentable {
    let initialURL: String
    @ObservedObject var box: EphemeralWebBox

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = mobileSafariUA
        webView.navigationDelegate = box
        box.webView = webView
        if let url = URL(string: initialURL) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct PlatformWebLoginView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let hint: String
    let initialURL: String
    let onHarvest: ([StoredCookie]) async throws -> Void
    let onDone: () -> Void

    @StateObject private var box = EphemeralWebBox()
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(ParcelAppearance.brand)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(ParcelAppearance.canvas)

                Divider().overlay(ParcelAppearance.divider)

                EphemeralWebView(initialURL: initialURL, box: box)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("登录完成") { Task { await complete() } }
                            .fontWeight(.semibold)
                    }
                }
            }
            .alert("未能读取登录态", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("继续登录", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
    }

    private func complete() async {
        guard let webView = box.webView else { return }
        busy = true
        defer { busy = false }
        let raw = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let cookies = raw.map(StoredCookie.init(httpCookie:))
        do {
            try await onHarvest(cookies)
            dismiss()
            onDone()
        } catch {
            self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - Shared Auth Field Helper

private struct AuthFieldContainer<Content: View>: View {
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ParcelAppearance.cardBorder, lineWidth: 0.75)
        )
    }
}

private struct AuthErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(ParcelAppearance.statusDanger)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundStyle(ParcelAppearance.statusDanger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ParcelAppearance.statusDangerSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - 拼多多登录（官方网页 + 粘贴 Cookie 双模式）

struct PDDLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    @State private var showWeb = false
    @State private var pastedCookie = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("官方网页登录")
                            .font(.headline)
                        Text("在拼多多官方网页点「手机登录」完成登录，看到订单页后点右上角「登录完成」。网页登录可能会使本机拼多多 App 退出登录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            showWeb = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "safari")
                                Text("打开拼多多网页登录")
                            }
                        }
                        .buttonStyle(ParcelPrimaryButtonStyle())
                    }
                    .padding(16)
                    .parcelCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("粘贴 Cookie（不挤掉拼多多 App）")
                            .font(.headline)
                        Text("支持抓包请求头 Cookie、AccessToken、Set-Cookie、cURL、JSON（如 Cookie-Editor）、Netscape 或单独的 PDDAccessToken 值。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        TextEditor(text: $pastedCookie)
                            .font(.caption.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($editorFocused)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .frame(minHeight: 112)
                            .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(editorFocused ? ParcelAppearance.brand : ParcelAppearance.cardBorder, lineWidth: editorFocused ? 1.2 : 0.75)
                            )

                        if let error {
                            AuthErrorBanner(message: error)
                        }

                        HStack(spacing: 10) {
                            Button("从剪贴板粘贴") {
                                pasteFromClipboard()
                            }
                            .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                            .disabled(busy)

                            Button {
                                Task { await importCookie() }
                            } label: {
                                if busy {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("导入 Cookie")
                                }
                            }
                            .buttonStyle(ParcelPrimaryButtonStyle())
                            .disabled(busy || pastedCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(16)
                    .parcelCard()
                }
                .padding(ParcelAppearance.screenPadding)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("登录拼多多")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .sheet(isPresented: $showWeb) {
                PlatformWebLoginView(
                    title: "拼多多网页登录",
                    hint: "请在页面内完成登录并看到订单列表后，点右上角「登录完成」。",
                    initialURL: "https://mobile.yangkeduo.com/orders.html",
                    onHarvest: { cookies in try await PDDClient.shared.saveLogin(cookies: cookies) },
                    onDone: {
                        showWeb = false
                        dismiss()
                        onDone()
                    }
                )
            }
        }
    }

    private func pasteFromClipboard() {
        editorFocused = false
        let text = UIPasteboard.general.string ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            error = "剪贴板为空或未授予粘贴权限，也可直接长按上方输入框手动粘贴。"
        } else {
            pastedCookie = text
            error = nil
        }
    }

    private func importCookie() async {
        editorFocused = false
        busy = true
        defer { busy = false }
        do {
            try await PDDClient.shared.savePastedCookie(pastedCookie)
            error = nil
            dismiss()
            onDone()
        } catch {
            self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - 丰巢登录（原生手机号 + 短信验证码）

struct FCLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    @State private var phone = PhoneInput.normalizePhone(FCClient.phone)
    @State private var smsCode = ""
    @State private var pending: FCPendingLogin?
    @State private var busy = false
    @State private var countdown = 0
    @State private var countdownTask: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("丰巢短信登录")
                            .font(.headline)
                        Text("仅用于接收丰巢登录短信验证码，凭据保存在本机 Keychain。若丰巢要求滑块验证，请稍后再试。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        AuthFieldContainer(icon: "iphone") {
                            TextField("11 位手机号", text: PhoneInput.phoneBinding($phone))
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .disabled(busy)
                        }

                        HStack(spacing: 10) {
                            AuthFieldContainer(icon: "number") {
                                TextField("短信验证码", text: PhoneInput.digitsBinding($smsCode, limit: 8))
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                    .disabled(busy)
                            }

                            Button(countdown > 0 ? "\(countdown)s"
                                   : (pending != nil ? "重新发送" : "获取验证码")) {
                                Task { await sendSMS() }
                            }
                            .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                            .disabled(busy || countdown > 0 || phone.count != 11)
                            .fixedSize()
                        }

                        if pending != nil {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .accessibilityHidden(true)
                                Text("短信已发送，请输入验证码完成登录。")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(ParcelAppearance.statusReady)
                        }

                        if let error {
                            AuthErrorBanner(message: error)
                        }

                        Button {
                            Task { await login() }
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView().tint(.white) }
                                Text(busy ? "处理中…" : "登录丰巢")
                            }
                        }
                        .buttonStyle(ParcelPrimaryButtonStyle())
                        .disabled(busy || pending == nil || smsCode.isEmpty)
                    }
                    .padding(16)
                    .parcelCard()
                }
                .padding(ParcelAppearance.screenPadding)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("登录丰巢")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onDisappear {
                countdownTask?.cancel()
                countdownTask = nil
            }
        }
    }

    private func sendSMS() async {
        busy = true
        defer { busy = false }
        do {
            pending = try await FCClient.shared.sendCode(phone: PhoneInput.normalizePhone(phone))
            error = nil
            countdownTask?.cancel()
            countdown = 60
            countdownTask = Task {
                while countdown > 0 && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if !Task.isCancelled && countdown > 0 { countdown -= 1 }
                }
            }
        } catch {
            self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func login() async {
        guard let pending else { return }
        busy = true
        defer { busy = false }
        do {
            try await FCClient.shared.login(pending: pending, smsCode: PhoneInput.digitsOnly(smsCode, limit: 8))
            error = nil
            dismiss()
            onDone()
        } catch {
            self.error = (error as? CarrierError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - 中通登录

struct ZTOLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    @State private var phone = PhoneInput.normalizePhone(ZTOClient.phone)
    @State private var phoneEdited = false
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var showWeb = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("密码登录（免滑块，推荐）")
                            .font(.headline)

                        AuthFieldContainer(icon: "iphone") {
                            TextField("11 位手机号", text: Binding(
                                get: { phone },
                                set: {
                                    phone = PhoneInput.normalizePhone($0)
                                    phoneEdited = true
                                }
                            ))
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .disabled(busy)
                        }

                        AuthFieldContainer(icon: "lock") {
                            SecureField("中通账号密码", text: $password)
                                .disabled(busy)
                        }

                        if let error {
                            AuthErrorBanner(message: error)
                        }

                        Button {
                            Task { await login() }
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView().tint(.white) }
                                Text(busy ? "登录中…" : "登录中通")
                            }
                        }
                        .buttonStyle(ParcelPrimaryButtonStyle())
                        .disabled(busy || phone.count != 11 || password.isEmpty)
                    }
                    .padding(16)
                    .parcelCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("官网短信登录")
                            .font(.headline)
                        Text("中通发短信前要过滑块验证码，请在官网页面完成登录，完成后点右上角「完成」自动取登录态。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("打开中通官网登录") { showWeb = true }
                            .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .parcelCard()
                }
                .padding(ParcelAppearance.screenPadding)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("登录中通")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .sheet(isPresented: $showWeb) {
                NavigationStack {
                    ZTOWebView()
                        .navigationTitle("中通官网登录")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { showWeb = false }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { Task { await harvestCookie() } }
                                    .fontWeight(.semibold)
                            }
                        }
                }
            }
        }
    }

    private func login() async {
        busy = true
        defer { busy = false }
        do {
            try await ZTOClient.shared.loginByPassword(
                phone: PhoneInput.normalizePhone(phone),
                password: password)
            error = nil
            dismiss()
            onDone()
        } catch {
            self.error = (error as? CarrierError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func harvestCookie() async {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let token = cookies.first {
            $0.name == "OFFICIAL_TOKEN" && ($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() == "zto.com" || $0.domain.lowercased().hasSuffix(".zto.com")) && !$0.value.isEmpty
        }?.value ?? ""
        if token.isEmpty {
            error = "没取到中通登录态：请确认已在官网页面登录成功（能看到「我的快递」）再点完成。"
            showWeb = false
            return
        }
        do {
            // 仅在本次表单明确输入了 11 位手机号时绑定，避免网页换号时误沿用旧账号手机号。
            let normalized = (phoneEdited && phone.count == 11) ? PhoneInput.normalizePhone(phone) : ""
            try ZTOClient.saveToken(token, phone: normalized)
            showWeb = false
            dismiss()
            onDone()
        } catch {
            self.error = error.localizedDescription
            showWeb = false
        }
    }
}

private struct ZTOWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = mobileSafariUA
        if let url = URL(string: "https://www.zto.com/") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - 圆通登录

struct YTOLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    @State private var phone = PhoneInput.normalizePhone(YTOClient.phone)
    @State private var captchaCode = ""
    @State private var smsCode = ""
    @State private var captchaImage: UIImage?
    @State private var randValue = ""
    @State private var busy = false
    @State private var smsSent = false
    @State private var countdown = 0
    @State private var countdownTask: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("圆通短信登录")
                            .font(.headline)

                        AuthFieldContainer(icon: "iphone") {
                            TextField("11 位手机号", text: PhoneInput.phoneBinding($phone))
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .disabled(busy)
                        }

                        HStack(spacing: 10) {
                            AuthFieldContainer(icon: "checkmark.shield") {
                                TextField("4 位图形码", text: Binding(
                                    get: { captchaCode },
                                    set: { captchaCode = String($0.filter { !$0.isWhitespace }.prefix(4)) }
                                ))
                                .keyboardType(.asciiCapable)
                                .autocorrectionDisabled()
                                .disabled(busy)
                            }

                            Button {
                                Task { await loadCaptcha() }
                            } label: {
                                Group {
                                    if let captchaImage {
                                        Image(uiImage: captchaImage)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(height: 38)
                                    } else {
                                        ProgressView()
                                    }
                                }
                                .frame(width: 104, height: 48)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(ParcelAppearance.cardBorder, lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                            .accessibilityLabel("换一张图形验证码")
                        }

                        HStack(spacing: 10) {
                            AuthFieldContainer(icon: "number") {
                                TextField("短信验证码", text: PhoneInput.digitsBinding($smsCode, limit: 8))
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                    .disabled(busy)
                            }

                            Button(countdown > 0 ? "\(countdown)s"
                                   : (smsSent ? "重新发送" : "获取验证码")) {
                                Task { await sendSMS() }
                            }
                            .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                            .disabled(busy || countdown > 0 || phone.count != 11 || captchaCode.count != 4)
                            .fixedSize()
                        }

                        if phone.count != 11 {
                            Text("手机号还差 \(11 - phone.count) 位")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if captchaCode.count != 4 {
                            Text("图形码还差 \(4 - captchaCode.count) 位，点右侧图片可换一张")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if smsSent {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .accessibilityHidden(true)
                                Text("短信已发送，请查收后输入验证码登录。")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(ParcelAppearance.statusReady)
                        }

                        if let error {
                            AuthErrorBanner(message: error)
                        }

                        Button {
                            Task { await login() }
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView().tint(.white) }
                                Text(busy ? "处理中…" : "登录圆通")
                            }
                        }
                        .buttonStyle(ParcelPrimaryButtonStyle())
                        .disabled(busy || phone.count != 11 || smsCode.isEmpty)
                    }
                    .padding(16)
                    .parcelCard()
                }
                .padding(ParcelAppearance.screenPadding)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("登录圆通")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await loadCaptcha() }
            .onDisappear {
                countdownTask?.cancel()
                countdownTask = nil
            }
        }
    }

    private func loadCaptcha(preserveError: Bool = false) async {
        do {
            let result = try await YTOClient.shared.captcha()
            captchaImage = UIImage(data: result.image)
            randValue = result.randValue
            captchaCode = ""
            if captchaImage == nil {
                error = "图形码图片无法显示，请换一张"
            } else if !preserveError {
                error = nil
            }
        } catch {
            if !preserveError {
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func sendSMS() async {
        busy = true
        defer { busy = false }
        do {
            try await YTOClient.shared.sendSMS(
                phone: PhoneInput.normalizePhone(phone),
                captchaCode: captchaCode,
                randValue: randValue)
            smsSent = true
            error = nil
            countdownTask?.cancel()
            countdown = 60
            countdownTask = Task {
                while countdown > 0 && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if !Task.isCancelled && countdown > 0 { countdown -= 1 }
                }
            }
        } catch {
            // 先把服务端错误明确显示出来，再刷新图形码（刷新不能清掉错误）
            self.error = "发送短信失败："
                + ((error as? CarrierError)?.errorDescription
                   ?? error.localizedDescription)
            await loadCaptcha(preserveError: true)
        }
    }

    private func login() async {
        busy = true
        defer { busy = false }
        do {
            try await YTOClient.shared.loginBySMS(
                phone: PhoneInput.normalizePhone(phone),
                code: PhoneInput.digitsOnly(smsCode, limit: 8))
            error = nil
            dismiss()
            onDone()
        } catch {
            self.error = (error as? CarrierError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

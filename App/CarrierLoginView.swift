import SwiftUI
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

/// Three independent accounts; only a completed sync verifies a session.
struct AccountsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PackageStore
    @State private var showTaobao = false
    @State private var showZTOLogin = false
    @State private var showYTOLogin = false
    @State private var logoutTarget: PackageStore.Channel?
    @State private var confirmLogout = false
    @State private var logoutError: String?
    @AppStorage("compactParcelRows") private var compactParcelRows = false
    @AppStorage("groupPickupByStation") private var groupPickupByStation = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("连接你的快递账号")
                            .font(.title2.weight(.bold))
                        Text("各平台独立管理，仅同步可用的账号。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        accountRow(.cainiao, title: "淘宝 / 菜鸟", subtitle: "收件 · 亲友件",
                                   symbol: "bag.fill", color: .orange, phone: "",
                                   login: { showTaobao = true }, logout: { requestLogout(.cainiao) })
                        Divider().padding(.leading, 66)
                        accountRow(.zto, title: "中通快递", subtitle: "收件 · 寄件 · 亲友件",
                                   symbol: "shippingbox.fill", color: .blue, phone: ZTOClient.phone,
                                   login: { showZTOLogin = true }, logout: { requestLogout(.zto) })
                        Divider().padding(.leading, 66)
                        accountRow(.yto, title: "圆通速递", subtitle: "收件 · 寄件",
                                   symbol: "shippingbox.fill", color: .purple, phone: YTOClient.phone,
                                   login: { showYTOLogin = true }, logout: { requestLogout(.yto) })
                    }
                    .background(ParcelAppearance.card, in: RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("包裹同步", systemImage: "arrow.triangle.2.circlepath")
                                .font(.headline)
                            Spacer()
                            if store.isLoading { ProgressView() }
                            else if store.accountStates.values.contains(where: { $0.canSync }) {
                                Menu {
                                    Button("同步全部账号") { Task { await store.refresh() } }
                                    Button("完整同步（180 天）") { Task { await store.refresh(full: true) } }
                                } label: { Text("同步") }
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                        }
                        Text("按运单号合并去重。未登录或已确认过期的平台不会发起列表同步请求。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let last = store.lastUpdated {
                            Label {
                                Text("最近同步：" + last.formatted(
                                    .dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))))
                            } icon: {
                                Image(systemName: "clock")
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                        }
                        Divider()
                        Label("浏览偏好", systemImage: "list.bullet")
                            .font(.headline)
                        Toggle("紧凑显示已签收包裹", isOn: $compactParcelRows)
                        Toggle("待取件按驿站分组", isOn: $groupPickupByStation)
                        Divider()
                        Label("隐私与安全", systemImage: "lock.shield")
                            .font(.headline)
                        Text("淘宝 Cookie 和中通、圆通 Token 仅保存在本机。待验证不代表已登录；同步失败不会自动清除凭据。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ParcelAppearance.card, in: RoundedRectangle(cornerRadius: 18))
                }
                .padding(16)
            }
            .background(ParcelAppearance.canvas)
            .navigationTitle("账号管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
            .task { await store.reloadAccountStates() }
            .sheet(isPresented: $showTaobao) {
                LoginView { changed(.cainiao) }
            }
            .sheet(isPresented: $showZTOLogin) {
                ZTOLoginView { changed(.zto) }
            }
            .sheet(isPresented: $showYTOLogin) {
                YTOLoginView { changed(.yto) }
            }
            .alert("退出登录？", isPresented: $confirmLogout) {
                Button("取消", role: .cancel) { logoutTarget = nil }
                Button("退出登录", role: .destructive) {
                    guard let target = logoutTarget else { return }
                    logoutTarget = nil
                    Task {
                        do {
                            switch target {
                            case .zto: try ZTOClient.logout()
                            case .yto: try YTOClient.logout()
                            case .cainiao: await MtopClient.shared.logout()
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

    private func changed(_ channel: PackageStore.Channel) {
        Task { await store.accountDidChange(channel) }
    }

    private func requestLogout(_ channel: PackageStore.Channel) {
        logoutTarget = channel
        confirmLogout = true
    }

    private func statusColor(_ state: AccountSyncState) -> Color {
        switch state {
        case .verified: return .green
        case .expired, .failed: return .orange
        case .notLoggedIn, .saved: return .secondary
        }
    }

    private func accountRow(_ channel: PackageStore.Channel, title: String, subtitle: String,
                            symbol: String, color: Color, phone: String,
                            login: @escaping () -> Void, logout: (() -> Void)? = nil) -> some View {
        let state = store.accountStates[channel]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 42, height: 42)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                    if state?.hasCredentials == true, let date = store.lastSync(channel) {
                        Text("同步：" + date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if state?.hasCredentials == true, phone.count >= 7 {
                        Text(String(phone.prefix(3)) + "****" + String(phone.suffix(4)))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if let state {
                    Label(state.title, systemImage: state == .expired ? "exclamationmark.circle.fill" : (state == .verified ? "checkmark.circle.fill" : "circle"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(statusColor(state))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView().accessibilityLabel("检查本机凭据")
                }
            }
            if state == .expired {
                Text("登录已失效，同步已暂停。重新登录即可恢复。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.leading, 54)
            }
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                if let state, state.hasCredentials, let logout {
                    Button("退出", role: .destructive, action: logout)
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                }
                if state?.canSync == true {
                    Button {
                        Task { await store.refresh(channel: channel) }
                    } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("仅同步" + channel.title)
                    .disabled(store.isLoading)
                }
                Button(state?.hasCredentials == true ? "重新登录" : "登录", action: login)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(state == .expired ? Color.orange : Color.accentColor)
                    .frame(minHeight: 44)
                    .disabled(state == nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - 中通登录

struct ZTOLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    @State private var phone = PhoneInput.normalizePhone(ZTOClient.phone)
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var showWeb = false

    var body: some View {
        NavigationStack {
            Form {
                Section("密码登录（免滑块，推荐）") {
                    TextField("手机号", text: PhoneInput.phoneBinding($phone))
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                    SecureField("中通账号密码", text: $password)
                    Button {
                        Task { await login() }
                    } label: {
                        if busy {
                            HStack { ProgressView(); Text("登录中…") }
                        } else {
                            Text("登录")
                        }
                    }
                    .disabled(busy || phone.count != 11 || password.isEmpty)
                }
                Section("短信登录") {
                    Text("中通发短信前要过滑块验证码，请在官网页面完成登录，完成后点右上角「完成」自动取登录态。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("打开中通官网登录") { showWeb = true }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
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
            try ZTOClient.saveToken(token, phone: PhoneInput.normalizePhone(phone))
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
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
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
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("手机号") {
                    TextField("手机号", text: PhoneInput.phoneBinding($phone))
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                }
                Section("图形验证码") {
                    HStack {
                        TextField("4 位图形码", text: Binding(get: { captchaCode }, set: { captchaCode = String($0.filter { !$0.isWhitespace }.prefix(4)) }))
                            .keyboardType(.asciiCapable)
                            .autocorrectionDisabled()
                        Spacer()
                        if let captchaImage {
                            Image(uiImage: captchaImage)
                                .resizable()
                                .scaledToFit()
                                .frame(height: 36)
                                .onTapGesture { Task { await loadCaptcha() } }
                        } else {
                            ProgressView()
                        }
                    }
                    Button("换一张图形码") { Task { await loadCaptcha() } }
                        .disabled(busy)
                }
                Section("短信验证码") {
                    Button(countdown > 0 ? "\(countdown) 秒后可重发"
                           : (smsSent ? "重新发送短信" : "发送短信验证码")) {
                        Task { await sendSMS() }
                    }
                    .disabled(busy || countdown > 0
                              || phone.count != 11
                              || captchaCode.count != 4)
                    if phone.count != 11 {
                        Text("手机号还差 \(11 - phone.count) 位")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if captchaCode.count != 4 {
                        Text("图形码还差 \(4 - captchaCode.count) 位")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if smsSent {
                        Text("短信已发送，请查收后输入验证码登录。")
                            .font(.caption).foregroundStyle(.green)
                    }
                    TextField("短信验证码", text: PhoneInput.digitsBinding($smsCode, limit: 8))
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button {
                        Task { await login() }
                    } label: {
                        if busy {
                            HStack { ProgressView(); Text("处理中…") }
                        } else {
                            Text("登录")
                        }
                    }
                    .disabled(busy || phone.count != 11 || smsCode.isEmpty)
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("登录圆通")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await loadCaptcha() }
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
            countdown = 60
            Task {
                while countdown > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if countdown > 0 { countdown -= 1 }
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

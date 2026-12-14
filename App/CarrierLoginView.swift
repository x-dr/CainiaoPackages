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

/// 账号页：淘宝（菜鸟）/ 中通 / 圆通 登录状态与登录入口。
/// 中通短信发码要过滑块，优先密码登录（免滑块），或官网 WebView 登录后取 cookie；
/// 圆通图形码+短信纯原生。登录成功后回调刷新列表。
struct AccountsView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    @State private var showTaobao = false
    @State private var showZTOLogin = false
    @State private var showYTOLogin = false
    @State private var ztoLoggedIn = ZTOClient.isLoggedIn
    @State private var ytoLoggedIn = YTOClient.isLoggedIn

    var body: some View {
        NavigationStack {
            List {
                Section("菜鸟（淘宝账号）") {
                    Button("登录淘宝账号") { showTaobao = true }
                }
                Section("中通快递") {
                    if ztoLoggedIn {
                        LabeledContent("状态", value: "已登录 \(masked(ZTOClient.phone))")
                        Button("退出中通登录", role: .destructive) {
                            ZTOClient.logout()
                            ztoLoggedIn = false
                            onDone()
                        }
                    } else {
                        LabeledContent("状态", value: "未登录")
                    }
                    Button(ztoLoggedIn ? "重新登录中通" : "登录中通") {
                        showZTOLogin = true
                    }
                }
                Section("圆通速递") {
                    if ytoLoggedIn {
                        LabeledContent("状态", value: "已登录 \(masked(YTOClient.phone))")
                        Button("退出圆通登录", role: .destructive) {
                            YTOClient.logout()
                            ytoLoggedIn = false
                            onDone()
                        }
                    } else {
                        LabeledContent("状态", value: "未登录")
                    }
                    Button(ytoLoggedIn ? "重新登录圆通" : "登录圆通") {
                        showYTOLogin = true
                    }
                }
                Section {
                    Text("中通/圆通登录后，收件会与菜鸟按运单号合并去重（补漏件与取件码），寄件在「寄件」Tab。token 只存在本机 Keychain。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showTaobao) {
                LoginView { onDone() }
            }
            .sheet(isPresented: $showZTOLogin) {
                ZTOLoginView {
                    ztoLoggedIn = ZTOClient.isLoggedIn
                    onDone()
                }
            }
            .sheet(isPresented: $showYTOLogin) {
                YTOLoginView {
                    ytoLoggedIn = YTOClient.isLoggedIn
                    onDone()
                }
            }
        }
    }

    private func masked(_ phone: String) -> String {
        guard phone.count >= 7 else { return phone }
        return String(phone.prefix(3)) + "****" + String(phone.suffix(4))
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
            $0.name == "OFFICIAL_TOKEN" && $0.domain.contains("zto.com") && !$0.value.isEmpty
        }?.value ?? ""
        if token.isEmpty {
            error = "没取到中通登录态：请确认已在官网页面登录成功（能看到「我的快递」）再点完成。"
            showWeb = false
            return
        }
        ZTOClient.saveToken(token, phone: PhoneInput.normalizePhone(phone))
        showWeb = false
        dismiss()
        onDone()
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

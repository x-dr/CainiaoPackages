import SwiftUI
import WebKit

/// 淘宝网页登录。登录态 Cookie 存在默认 WKWebsiteDataStore，
/// MtopClient 直接从同一存储取 Cookie 调接口，无需手动复制。
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            TaobaoWebView()
                .navigationTitle("登录淘宝账号")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("登录完成") {
                            SessionLedger.reset("cainiao")
                            dismiss()
                            onDone()
                        }
                    }
                }
        }
    }
}

private struct TaobaoWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()  // 持久化登录态
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        // 订单页：未登录会自动跳登录页，登录后能看到订单即说明会话有效
        if let url = URL(string: "https://h5.m.taobao.com/mlapp/olist.html") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

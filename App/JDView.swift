import SwiftUI
import WebKit

/// 京东账号包裹：先在京东物流官网登录，再拉收件/寄件列表。
struct JDView: View {
    @State private var parcels: [ParcelItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var showLogin = false

    var body: some View {
        List {
            if let error {
                Section { Text(error).foregroundStyle(.orange) }
            }
            if parcels.isEmpty && !loading {
                Section {
                    Text("点右上角「登录京东」在官网登录后，回来点「刷新」拉取京东账号下的收件/寄件包裹。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(parcels) { pkg in
                NavigationLink {
                    PackageDetailView(parcel: pkg, usesJD: true)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(pkg.company).font(.subheadline.bold())
                            Text(pkg.statusText).font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(pkg.mailNo).font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if !pkg.latest.isEmpty {
                            Text(pkg.latest).font(.caption)
                                .foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
        }
        .navigationTitle("京东包裹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("登录京东") { showLogin = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    if loading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading)
            }
        }
        .sheet(isPresented: $showLogin) {
            NavigationStack {
                JDLoginWebView()
                    .navigationTitle("登录京东物流")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") {
                                showLogin = false
                                Task {
                                    try? await Task.sleep(nanoseconds: 600_000_000)
                                    await load()
                                }
                            }
                        }
                    }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            parcels = try await JDClient.shared.accountParcels()
            error = nil
        } catch let e as MtopError {
            error = e.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct JDLoginWebView: UIViewRepresentable {
    // 独立 WebView 实例（共用默认数据存储，登录 cookie 与 JDClient 共享），
    // 避免 sheet 关闭时把 JDClient 的 WebView 从层级摘掉导致崩溃。
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = JDClient.shared.webView.customUserAgent
        webView.load(URLRequest(url: URL(string: "https://sso.jdl.com/sso/login?from=jdlwl_pc&ReturnUrl=https%3A%2F%2Fwww.jdl.com%2F")!))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

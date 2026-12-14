import SwiftUI
import CoreImage.CIFilterBuiltins

/// 菜鸟驿站出库身份码（接口未验证，失败时展示错误）。
struct IdentityView: View {
    @State private var code = ""
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(spacing: 20) {
            if loading {
                ProgressView("获取身份码…")
            } else if let error {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle).foregroundStyle(.orange)
                Text(error).multilineTextAlignment(.center)
                Text("身份码接口可能不开放给 H5 登录态，可继续用菜鸟 App 出库。")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await load() } }
            } else {
                if let image = qrImage(code) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 220, height: 220)
                }
                Text(code)
                    .font(.title2.bold().monospaced())
                    .textSelection(.enabled)
                Button("刷新") { Task { await load() } }
            }
        }
        .padding()
        .navigationTitle("身份码")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            code = try await MtopClient.shared.identityCode()
        } catch let e as MtopError {
            error = e.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func qrImage(_ string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

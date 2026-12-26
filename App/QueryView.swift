import SwiftUI
import UIKit

/// 查询由 View 生命周期管理；返回首页后取消请求，不发布错误或过期结果。
struct QueryView: View {
    var initialMailNo: String = ""
    var onSaved: () -> Void = {}

    private struct Request: Hashable {
        let id = UUID()
        let mailNo: String
    }

    @State private var mailNo = ""
    @State private var company = ""
    @State private var status = ""
    @State private var nodes: [TraceNode] = []
    @State private var loading = false
    @State private var error: String?
    @State private var queried = ""
    @State private var request: Request?
    @State private var initialized = false
    @State private var saved = false
    @State private var confirmClear = false
    @FocusState private var inputFocused: Bool
    @AppStorage("queryHistory") private var historyRaw = ""

    private var history: [String] {
        historyRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("查询快递", systemImage: "shippingbox")
                        .font(.headline)
                    Text("输入运单号，查看物流动态。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("输入运单号", text: $mailNo)
                            .font(.body.monospacedDigit())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.characters)
                            .submitLabel(.search)
                            .focused($inputFocused)
                            .disabled(loading)
                            .onSubmit { beginQuery() }
                        if !mailNo.isEmpty {
                            Button {
                                mailNo = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("清除运单号")
                            .disabled(loading)
                        }
                        Button {
                            if let text = UIPasteboard.general.string {
                                mailNo = TrackingNumber.normalize(text)
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("粘贴运单号")
                        .disabled(loading)
                    }
                    .padding(12)
                    .background(ParcelAppearance.muted, in: RoundedRectangle(cornerRadius: 12))
                    if !mailNo.isEmpty && !TrackingNumber.isValid(mailNo) {
                        Text("请输入 4–64 位字母、数字或连字符。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button {
                        beginQuery()
                    } label: {
                        HStack(spacing: 8) {
                            if loading { ProgressView().tint(.white) }
                            else { Image(systemName: "magnifyingglass") }
                            Text(loading ? "查询中…" : "查询物流")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || !TrackingNumber.isValid(mailNo))
                }
                .padding(.vertical, 6)
            }

            if !queried.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(company.isEmpty ? "物流查询结果" : company).font(.headline)
                            Spacer()
                            if !status.isEmpty { ParcelBadge(title: status, color: .accentColor) }
                        }
                        HStack {
                            Text(queried).font(.subheadline.monospaced()).textSelection(.enabled)
                            Spacer(minLength: 4)
                            Button {
                                UIPasteboard.general.string = queried
                                UISelectionFeedbackGenerator().selectionChanged()
                            } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("复制运单号")
                        }
                        if saved {
                            Label("已添加到手动查询", systemImage: "checkmark.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("物流轨迹") {
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在获取物流轨迹…").font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else if let error {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("查询失败", systemImage: "exclamationmark.circle")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                            Text(error).font(.caption).foregroundStyle(.secondary)
                            Button("重新查询") { mailNo = queried; beginQuery() }
                                .font(.subheadline.weight(.medium)).buttonStyle(.borderless)
                        }
                        .padding(.vertical, 5)
                    } else if nodes.isEmpty {
                        Label("暂无轨迹，可能尚未揽收或单号有误", systemImage: "shippingbox")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                            ParcelTraceRow(node: node, isFirst: index == 0, isLast: index == nodes.count - 1)
                                .listRowSeparator(.hidden)
                        }
                    }
                }
            }

            if !history.isEmpty {
                Section {
                    ForEach(history, id: \.self) { item in
                        Button {
                            mailNo = item
                            beginQuery()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                                Text(item).font(.subheadline.monospacedDigit()).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .disabled(loading)
                        .contextMenu { ParcelCopyButton(title: "复制运单号", value: item) }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                historyRaw = history.filter { $0 != item }.joined(separator: ",")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("最近查询")
                        Spacer()
                        Button("清空") { confirmClear = true }
                            .font(.caption.weight(.medium))
                            .disabled(loading)
                    }
                }
            } else if queried.isEmpty {
                Section {
                    Label("查询成功的包裹会自动保存到首页「手动」分类。", systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ParcelAppearance.canvas)
        .navigationTitle("快递查询")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清空最近查询记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空记录", role: .destructive) { historyRaw = "" }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已保存的手动包裹不受影响。")
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if !initialMailNo.isEmpty {
                mailNo = initialMailNo
                beginQuery()
            }
        }
        .task(id: request) {
            guard let work = request else { return }
            await query(work)
        }
        .onDisappear {
            request = nil
            loading = false
        }
    }

    private func beginQuery() {
        let no = TrackingNumber.normalize(mailNo)
        guard TrackingNumber.isValid(no), !loading else { return }
        inputFocused = false
        mailNo = no
        queried = no
        company = ""
        status = ""
        nodes = []
        error = nil
        saved = false
        loading = true
        request = Request(mailNo: no)
    }

    private func query(_ work: Request) async {
        guard request == work else { return }
        defer { if request == work { loading = false } }
        do {
            try Task.checkCancellation()
            let result = try await fetchMultiChannelTrace(mailNo: work.mailNo)
            try Task.checkCancellation()
            guard request == work else { return }
            // Only fill metadata from an exact waybill match; never infer company
            // or delivery status from a number prefix.
            let cached = PackageStore.loadCache().first { $0.mailNo.caseInsensitiveCompare(work.mailNo) == .orderedSame }
            let manual = ManualStore.load().first { $0.mailNo.caseInsensitiveCompare(work.mailNo) == .orderedSame }
            company = result.company.isEmpty ? (cached?.company ?? manual?.company ?? "") : result.company
            status = result.status.isEmpty ? (cached?.statusText ?? manual?.status ?? "") : result.status
            nodes = result.nodes
            if !nodes.isEmpty {
                ManualStore.upsert(ManualParcel(
                    mailNo: work.mailNo, company: company, status: status,
                    latest: nodes.first?.text ?? "", updatedAt: Date()))
                saved = true
                onSaved()
            }
            var h = history.filter { $0 != work.mailNo }
            h.insert(work.mailNo, at: 0)
            historyRaw = h.prefix(10).joined(separator: ",")
        } catch {
            guard request == work, !Task.isCancelled,
                  !RequestCancellation.isCancellation(error) else { return }
            self.error = (error as? MtopError)?.errorDescription
                ?? (error as? CarrierError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func fetchMultiChannelTrace(mailNo: String) async throws
        -> (company: String, status: String, nodes: [TraceNode]) {
        let upper = mailNo.uppercased()
        if upper.hasPrefix("JD"), (try? JDClient.accountIdentity()) != nil {
            if let nodes = try? await JDClient.shared.trace(mailNo: upper, orderId: nil, force: true), !nodes.isEmpty {
                return ("京东快递", "", nodes)
            }
        }
        if upper.hasPrefix("SF"), (try? SFClient.accountIdentity()) != nil {
            if let nodes = try? await SFClient.shared.trace(mailNo: upper, force: true), !nodes.isEmpty {
                return ("顺丰速运", "", nodes)
            }
        }
        if await MtopClient.shared.accountIdentity() != nil {
            let result = try await MtopClient.shared.traceDetailed(mailNo: upper, force: true)
            if !result.nodes.isEmpty { return result }
        }
        // 未登录淘宝或菜鸟无结果时，支持公开轨迹接口（圆通/中通）作为兜底。
        if upper.hasPrefix("YT") {
            if let nodes = try? await YTOClient.shared.trace(mailNo: upper, force: true), !nodes.isEmpty {
                return ("圆通速递", "", nodes)
            }
        }
        if let nodes = try? await ZTOClient.shared.trace(mailNo: upper, force: true), !nodes.isEmpty {
            return ("中通快递", "", nodes)
        }
        if !upper.hasPrefix("YT"),
           let nodes = try? await YTOClient.shared.trace(mailNo: upper, force: true), !nodes.isEmpty {
            return ("圆通速递", "", nodes)
        }
        if await MtopClient.shared.accountIdentity() == nil {
            throw MtopError.noLogin
        }
        return ("", "", [])
    }
}

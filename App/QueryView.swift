import SwiftUI
import UIKit

/// 快递查询：输入任意运单号查轨迹（菜鸟详情接口 + 淘宝轨迹兜底）。
struct QueryView: View {
    var initialMailNo: String = ""
    @State private var mailNo = ""
    @State private var company = ""
    @State private var status = ""
    @State private var nodes: [TraceNode] = []
    @State private var loading = false
    @State private var error: String?
    @State private var queried = ""
    @AppStorage("queryHistory") private var historyRaw = ""

    private var history: [String] {
        historyRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("输入运单号", text: $mailNo)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .submitLabel(.search)
                        .onSubmit { Task { await query() } }
                    Button {
                        if let s = UIPasteboard.general.string {
                            mailNo = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .buttonStyle(.borderless)
                }
                Button {
                    Task { await query() }
                } label: {
                    if loading {
                        HStack { ProgressView(); Text("查询中…") }
                    } else {
                        Text("查询").frame(maxWidth: .infinity)
                    }
                }
                .disabled(loading || mailNo.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !queried.isEmpty {
                Section {
                    CopyableParcelField("运单号", value: queried, monospaced: true)
                    CopyableParcelField("快递公司", value: company)
                    CopyableParcelField("状态", value: status)
                }
                Section("物流轨迹") {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else if nodes.isEmpty && !loading {
                        Text("暂无轨迹，可能单号有误或尚未揽收").foregroundStyle(.secondary)
                    } else {
                        ForEach(nodes) { node in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.text)
                                if !node.time.isEmpty {
                                    Text(node.time).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contextMenu {
                                ParcelCopyButton(title: "复制物流轨迹", value: [node.time, node.text].filter { !$0.isEmpty }.joined(separator: "\n"))
                            }
                        }
                    }
                }
            }

            if !history.isEmpty {
                Section("最近查询") {
                    ForEach(history, id: \.self) { item in
                        Button(item) {
                            mailNo = item
                            Task { await query() }
                        }
                        .foregroundStyle(.primary)
                    }
                    Button("清空记录", role: .destructive) { historyRaw = "" }
                }
            }
        }
        .task {
            if mailNo.isEmpty && !initialMailNo.isEmpty {
                mailNo = initialMailNo
                await query()
            }
        }
        .navigationTitle("快递查询")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func query() async {
        let no = mailNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !no.isEmpty, !loading else { return }
        mailNo = no
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result = try await MtopClient.shared.traceDetailed(mailNo: no)
            queried = no
            company = result.company
            status = result.status
            nodes = result.nodes
            if !result.nodes.isEmpty {
                ManualStore.upsert(ManualParcel(
                    mailNo: no, company: result.company, status: result.status,
                    latest: result.nodes.first?.text ?? "", updatedAt: Date()))
            }
            var h = history.filter { $0 != no }
            h.insert(no, at: 0)
            historyRaw = h.prefix(10).joined(separator: ",")
        } catch let e as MtopError {
            queried = no
            nodes = []
            error = e.errorDescription
        } catch {
            queried = no
            nodes = []
            self.error = error.localizedDescription
        }
    }
}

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mailNo = ""
    @State private var company = ""
    @State private var status = ""
    @State private var nodes: [TraceNode] = []
    @State private var sfDetail: SFWaybillDetail?
    @State private var loading = false
    @State private var error: String?
    @State private var queried = ""
    @State private var request: Request?
    @State private var initialized = false
    @State private var saved = false
    @State private var confirmClear = false
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool
    @AppStorage("queryHistory") private var historyRaw = ""

    private var history: [String] {
        historyRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                searchCard

                if !queried.isEmpty {
                    resultSummaryCard
                    if let sfDetail, !sfDetail.isEmpty {
                        sfDetailCard(sfDetail)
                    }
                    traceTimelineCard
                }

                if !history.isEmpty {
                    historyCard
                } else if queried.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(ParcelAppearance.brand)
                            .accessibilityHidden(true)
                        Text("查询成功的运单会自动保存到首页「手动」分类，随时下拉更新。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .parcelCard(radius: 14)
                }
            }
            .padding(.horizontal, ParcelAppearance.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(ParcelAppearance.canvas.ignoresSafeArea())
        .navigationTitle("快递查询")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if let toastMessage {
                CopyToastBanner(message: toastMessage)
                    .padding(.bottom, 22)
                    .padding(.horizontal, 20)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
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
            toastTask?.cancel()
            toastTask = nil
        }
    }

    // MARK: - Search Input Card

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("输入快递单号")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("自动匹配京东、顺丰、菜鸟、圆通、中通多渠道物流轨迹")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(inputFocused ? ParcelAppearance.brand : Color.secondary)
                    .accessibilityHidden(true)

                TextField("粘贴或输入运单号", text: $mailNo)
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
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除运单号")
                    .disabled(loading)
                }

                Button {
                    if let text = UIPasteboard.general.string {
                        mailNo = TrackingNumber.normalize(text)
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                } label: {
                    Text("粘贴")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ParcelAppearance.brand)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(ParcelAppearance.brandSoft, in: Capsule())
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("从剪贴板粘贴运单号")
                .disabled(loading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 50)
            .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(inputFocused ? ParcelAppearance.brand : ParcelAppearance.cardBorder, lineWidth: inputFocused ? 1.3 : 0.75)
            )

            if !mailNo.isEmpty && !TrackingNumber.isValid(mailNo) {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .accessibilityHidden(true)
                    Text("请输入 4–64 位字母、数字或连字符。")
                        .font(.caption)
                }
                .foregroundStyle(ParcelAppearance.statusAmber)
            }

            Button {
                beginQuery()
            } label: {
                HStack(spacing: 8) {
                    if loading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }
                    Text(loading ? "正在查询…" : "查询物流")
                }
            }
            .buttonStyle(ParcelPrimaryButtonStyle())
            .disabled(loading || !TrackingNumber.isValid(mailNo))
        }
        .padding(16)
        .parcelCard()
    }

    // MARK: - Result Cards

    private var resultSummaryCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text(company.isEmpty ? "物流查询结果" : company)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if !status.isEmpty {
                    ParcelBadge(title: status, color: ParcelAppearance.brand)
                }
            }

            HStack(spacing: 8) {
                Text(queried)
                    .font(.subheadline.weight(.semibold).monospaced())
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                InlineCopyButton(
                    value: queried,
                    label: "复制",
                    copiedLabel: "已复制",
                    accessibilityTitle: "复制运单号",
                    tint: ParcelAppearance.brand,
                    onCopied: { showToast("已复制运单号") }
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            if saved {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(ParcelAppearance.statusReady)
                        .accessibilityHidden(true)
                    Text("已自动保存到首页「手动」分类")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ParcelAppearance.statusReady)
                }
            }
        }
        .padding(16)
        .parcelCard()
    }

    @ViewBuilder
    private func sfDetailCard(_ detail: SFWaybillDetail) -> some View {
        let rows: [(String, String, Bool)] = [
            ("线路", detail.route, false),
            ("揽收时间", detail.consignedAt, true),
            ("费用明细", detail.feeSummary, true),
            ("寄件地址", detail.consignorAddress, false),
            ("收件地址", detail.addresseeAddress, false),
            ("取件地址", detail.pickupAddress, false),
            ("快递员", detail.courierName, false),
            ("快递员电话", detail.courierPhone, true)
        ].filter { !$0.1.isEmpty }

        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ParcelSectionHeader(title: "运单详情", symbol: "doc.text", accent: .secondary)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        CopyableParcelField(row.0, value: row.1, monospaced: row.2) {
                            showToast($0)
                        }
                        if index < rows.count - 1 {
                            Divider().overlay(ParcelAppearance.divider)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .parcelCard()
            }
        }
    }

    private var traceTimelineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ParcelSectionHeader(
                title: "物流轨迹",
                count: nodes.isEmpty ? nil : nodes.count,
                symbol: "location.fill",
                accent: ParcelAppearance.brand
            )

            VStack(alignment: .leading, spacing: 0) {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在获取物流轨迹…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 10)
                } else if let error {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(ParcelAppearance.statusAmber)
                                .accessibilityHidden(true)
                            Text("查询失败")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("重新查询") {
                            mailNo = queried
                            beginQuery()
                        }
                        .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                    }
                    .padding(.vertical, 4)
                } else if nodes.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("暂无轨迹，可能尚未揽收或单号有误")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                        ParcelTraceRow(
                            node: node,
                            isFirst: index == 0,
                            isLast: index == nodes.count - 1
                        )
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .parcelCard()
        }
    }

    // MARK: - Recent History Card

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ParcelSectionHeader(title: "最近查询", count: history.count, symbol: "clock.arrow.circlepath", accent: .secondary)
                Button("清空") { confirmClear = true }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 32)
                    .disabled(loading)
            }

            VStack(spacing: 0) {
                ForEach(Array(history.enumerated()), id: \.element) { index, item in
                    HStack(spacing: 10) {
                        Button {
                            mailNo = item
                            beginQuery()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                                Text(item)
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ParcelPressButtonStyle())
                        .disabled(loading)

                        Button {
                            historyRaw = history.filter { $0 != item }.joined(separator: ",")
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除查询记录 \(item)")
                    }
                    .contextMenu { ParcelCopyButton(title: "复制运单号", value: item) }

                    if index < history.count - 1 {
                        Divider().overlay(ParcelAppearance.divider)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .parcelCard()
        }
    }

    // MARK: - Query Logic (Preserved Verbatim)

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

    private func beginQuery() {
        let no = TrackingNumber.normalize(mailNo)
        guard TrackingNumber.isValid(no), !loading else { return }
        inputFocused = false
        mailNo = no
        queried = no
        company = ""
        status = ""
        nodes = []
        sfDetail = nil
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
            async let sfDetailTask = fetchSFDetailIfNeeded(mailNo: work.mailNo)
            let result = try await fetchMultiChannelTrace(mailNo: work.mailNo)
            let fetchedSFDetail = await sfDetailTask
            try Task.checkCancellation()
            guard request == work else { return }
            // Only fill metadata from an exact waybill match; never infer company
            // or delivery status from a number prefix.
            let cached = PackageStore.loadCache().first { $0.mailNo.caseInsensitiveCompare(work.mailNo) == .orderedSame }
            let manual = ManualStore.load().first { $0.mailNo.caseInsensitiveCompare(work.mailNo) == .orderedSame }
            company = result.company.isEmpty ? (cached?.company ?? manual?.company ?? "") : result.company
            status = result.status.isEmpty ? (cached?.statusText ?? manual?.status ?? "") : result.status
            nodes = result.nodes
            sfDetail = fetchedSFDetail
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

    private func fetchSFDetailIfNeeded(mailNo: String) async -> SFWaybillDetail? {
        guard !Task.isCancelled,
              mailNo.uppercased().hasPrefix("SF"),
              (try? SFClient.accountIdentity()) != nil else { return nil }
        return await SFClient.shared.waybillDetail(mailNo: mailNo, force: true)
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

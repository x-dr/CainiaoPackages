import SwiftUI
import UIKit

struct PackageListView: View {
    @StateObject private var store = PackageStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showLogin = false
    @State private var loginChannel: PackageStore.Channel?
    @State private var search = ""
    @State private var parcelFilter = ParcelFilter()
    @State private var showFilters = false
    @State private var tab: Tab = .all
    @State private var manualVersion = 0
    @AppStorage("hiddenSigned") private var hiddenRaw = ""
    @State private var refreshingManual = false
    @State private var selecting = false
    @State private var selection = TrackingNumberSelection()
    @State private var showCopyConfirmation = false
    @State private var copiedCount = 0
    @State private var copiedKind = "运单号"
    @AppStorage("groupPickupByStation") private var groupPickupByStation = false
    @State private var notes = ParcelNotes.load()
    @State private var noteTarget: String?
    @State private var noteDraft = ""
    @State private var showNoteEditor = false
    @State private var showArchiveConfirmation = false

    enum Tab: String, CaseIterable, Identifiable {
        case all = "全部", arrived = "待取", transit = "运输", signed = "签收", friend = "亲友", sent = "寄件", taobao = "淘宝", zto = "中通", yto = "圆通", manual = "手动"
        var id: String { rawValue }

        var accountSource: ParcelAccountSource? {
            switch self {
            case .taobao: return .cainiao
            case .zto: return .zto
            case .yto: return .yto
            default: return nil
            }
        }
    }

    private var searchResults: [ParcelItem] {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = store.packages.filter { !$0.isSigned || !hiddenSet.contains($0.mailNo) }
        guard !keyword.isEmpty else { return visible }
        return visible.filter {
            [$0.mailNo, $0.title, $0.company, $0.pickupCode, $0.station, $0.receiverDisplay, $0.sourceDesc, $0.route, $0.shopName ?? "", $0.senderName ?? "", $0.carrierSource ?? "", note(for: $0.mailNo)]
                .contains { $0.localizedCaseInsensitiveContains(keyword) }
        }
    }
    private var filtered: [ParcelItem] {
        searchResults.filter { parcelFilter.matches($0) }
    }
    private var hiddenSet: Set<String> {
        Set(hiddenRaw.split(separator: ",").map(String.init))
    }
    private var received: [ParcelItem] { filtered.filter { $0.isSentParcel != true } }
    private var arrived: [ParcelItem] {
        received.filter { $0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
    }
    private var inTransit: [ParcelItem] {
        received.filter { !$0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
    }
    private var signed: [ParcelItem] {
        received.filter { $0.isSigned && !hiddenSet.contains($0.mailNo) }
            .sorted { $0.signedDate > $1.signedDate }
    }
    private var friend: [ParcelItem] { received.filter { $0.isFriend } }
    private var sentParcels: [ParcelItem] {
        filtered.filter { $0.isSentParcel == true }
            .sorted { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) }
    }
    private func count(_ t: Tab) -> Int {
        switch t {
        case .all: return arrived.count + inTransit.count + signed.count
        case .arrived: return arrived.count
        case .transit: return inTransit.count
        case .signed: return signed.count
        case .friend: return friend.count
        case .sent: return sentParcels.count
        case .taobao: return accountParcels(.cainiao).count
        case .zto: return accountParcels(.zto).count
        case .yto: return accountParcels(.yto).count
        case .manual:
            _ = manualVersion
            return ManualStore.load().count
        }
    }

    private var visibleTrackingNumbers: [String] {
        let items: [ParcelItem]
        switch tab {
        case .all: items = arrived + inTransit + signed
        case .arrived: items = arrived
        case .transit: items = inTransit
        case .signed: items = signed
        case .friend: items = friend
        case .sent: items = sentParcels
        case .taobao, .zto, .yto:
            if let account = tab.accountSource {
                let parcels = accountParcels(account)
                let received = parcels.filter { $0.isSentParcel != true }
                items = received.filter { $0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
                    + received.filter { !$0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
                    + received.filter { $0.isSigned }.sorted { $0.signedDate > $1.signedDate }
                    + parcels.filter { $0.isSentParcel == true }.sorted { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) }
            } else { items = [] }
        case .manual:
            _ = manualVersion
            return ManualStore.load().map(\.mailNo).filter(TrackingNumberSelection.isSelectable)
        }
        return items.map(\.mailNo).filter(TrackingNumberSelection.isSelectable)
    }

    private var allVisibleSelected: Bool {
        let numbers = visibleTrackingNumbers
        return !numbers.isEmpty && numbers.allSatisfy { selection.contains($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let message = store.errorMessage, tab != .manual {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("同步提示", systemImage: "exclamationmark.triangle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(message).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("重试") { Task { await store.refresh() } }
                                    .disabled(store.isLoading)
                                Spacer()
                                if store.needsLogin { Button("账号管理") { showLogin = true } }
                                Button("关闭") { store.errorMessage = nil }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                }
                if store.accountStatusLoaded && !store.hasAccount && tab != .manual {
                    Section {
                        Button { showLogin = true } label: { Label("连接快递账号", systemImage: "person.crop.circle.badge.plus") }
                    }
                }
                if tab != .manual && !parcelFilter.isEmpty {
                    Section {
                        HStack {
                            Label("已筛选 \(parcelFilter.count) 项 · \(tab.accountSource.map { accountParcels($0).count } ?? filtered.count) 件", systemImage: "line.3.horizontal.decrease.circle.fill")
                                .font(.subheadline)
                            Spacer()
                            Button("清除") { parcelFilter = ParcelFilter() }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                switch tab {
                case .all:
                    section("待取件", arrived)
                    section("运输中", inTransit)
                    section("已签收", signed)
                case .arrived: section("待取件", arrived)
                case .transit: section("运输中", inTransit)
                case .signed:
                    section("已签收", signed)
                    if !hiddenSet.isEmpty {
                        Section {
                            Button("恢复已归档的 \(hiddenSet.count) 件") { hiddenRaw = "" }
                        }
                    }
                case .friend: section("亲友件", friend)
                case .sent:
                    if sentParcels.isEmpty {
                        Section("寄件") {
                            Text("登录中通/圆通后，这里显示你寄出的包裹。点左上角「账号」登录。")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        section("我寄出的", sentParcels)
                    }
                case .taobao: accountSection(.cainiao)
                case .zto: accountSection(.zto)
                case .yto: accountSection(.yto)
                case .manual: manualSection
                }
            }
            .navigationDestination(for: ParcelItem.self) { pkg in
                PackageDetailView(parcel: pkg)
            }
            .navigationTitle("我的快递")
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ParcelAppearance.canvas)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 7) {
                    HStack(spacing: 3) {
                        ForEach([Tab.all, .taobao, .zto, .yto]) { t in
                            Button {
                                tab = t
                            } label: {
                                VStack(spacing: 2) {
                                    HStack(spacing: 3) {
                                        Text(t.rawValue).font(.subheadline.weight(.semibold))
                                        if isExpired(t) {
                                            Image(systemName: "exclamationmark.circle.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                                .accessibilityLabel("登录过期")
                                        }
                                    }
                                    Text("\(count(t))").font(.caption2.monospacedDigit())
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(tab == t ? ParcelAppearance.card : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                                .foregroundStyle(tab == t ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(tab == t ? .isSelected : [])
                            .accessibilityHint(isExpired(t) ? "历史包裹可查看，长按可重新登录" : "")
                            .contextMenu {
                                if isExpired(t), let channel = accountChannel(t.accountSource) {
                                    Button {
                                        loginChannel = channel
                                    } label: {
                                        Label("重新登录" + channel.title, systemImage: "arrow.right.circle")
                                    }
                                }
                            }
                        }
                    }
                    .padding(4)
                    .background(ParcelAppearance.muted, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach([Tab.arrived, .transit, .signed, .friend, .sent, .manual]) { t in
                                    Button {
                                        tab = t
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(t.rawValue)
                                            Text("\(count(t))").monospacedDigit()
                                        }
                                        .font(.caption.weight(tab == t ? .semibold : .regular))
                                        .foregroundStyle(tab == t ? Color.white : Color.primary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 9)
                                        .fixedSize()
                                        .background(tab == t ? Color.accentColor : ParcelAppearance.muted, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                                    .id(t)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .onChange(of: tab) { value in
                            if value != .all && value.accountSource == nil {
                                withAnimation { proxy.scrollTo(value, anchor: .center) }
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
                .background(.bar)
            }
            .searchable(text: $search, prompt: "运单号 / 商品 / 店铺 / 收件人")
            .refreshable { await store.refresh() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { selectionBar }
            }
            .toolbar {
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") { endSelection() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(allVisibleSelected ? "取消全选" : "全选") { toggleVisibleSelection() }
                            .disabled(visibleTrackingNumbers.isEmpty)
                            .accessibilityHint("仅影响当前分类和筛选结果")
                    }
                } else {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showLogin = true
                    } label: {
                        HStack(spacing: 4) {
                            Text("账号")
                            if !store.expiredChannels.isEmpty {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .accessibilityLabel(store.expiredChannels.isEmpty ? "账号管理" : "账号管理，存在登录过期账号")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFilters = true
                    } label: {
                        Image(systemName: parcelFilter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("筛选包裹")
                    .disabled(tab == .manual)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selecting = true
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .accessibilityLabel("多选运单号")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        QueryView(onSaved: { manualVersion += 1 })
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if store.isLoading {
                        ProgressView()
                    } else {
                        Button { Task { await store.refresh() } } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                }
            }
            .alert("已复制 \(copiedCount) 个" + copiedKind, isPresented: $showCopyConfirmation) {
                Button("确定", role: .cancel) {}
            } message: {
                Text("每行一个，可直接粘贴到其他应用。")
            }
            .alert("包裹备注", isPresented: $showNoteEditor) {
                TextField("输入备注（最多160字）", text: $noteDraft)
                Button("取消", role: .cancel) { noteTarget = nil }
                Button("保存") { saveNote() }
            }
            .confirmationDialog("归档所选已签收包裹？", isPresented: $showArchiveConfirmation, titleVisibility: .visible) {
                Button("归档已签收包裹", role: .destructive) { archiveSelection() }
                Button("取消", role: .cancel) {}
            } message: { Text("未签收和手动查询记录不受影响，可在签收分类恢复。") }
            .overlay {
                if tab != .manual && tab.accountSource == nil && count(tab) == 0 && !store.isLoading && store.errorMessage == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "shippingbox")
                            .font(.largeTitle).foregroundStyle(.secondary)
                        Text(!store.accountStatusLoaded ? "正在检查账号" : (store.needsLogin ? "尚未登录" : (search.isEmpty && parcelFilter.isEmpty ? "暂无包裹" : "没有匹配结果")))
                            .font(.headline)
                        Text(store.needsLogin ? "在账号管理中连接平台" : (parcelFilter.isEmpty ? "下拉刷新试试" : "调整筛选条件或清除筛选"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding()
                    .allowsHitTesting(false)
                }
            }
            .sheet(isPresented: $showFilters) {
                ParcelFilterView(parcels: searchResults.filter { tab.accountSource?.matches($0) ?? true }, draft: parcelFilter) { selection in
                    parcelFilter = selection
                    if tab.accountSource == nil { tab = .all }
                }
            }
            .sheet(isPresented: $showLogin) {
                AccountsView(store: store)
            }
            .sheet(item: $loginChannel) { channel in
                switch channel {
                case .cainiao: LoginView { reauthenticated(channel) }
                case .zto: ZTOLoginView { reauthenticated(channel) }
                case .yto: YTOLoginView { reauthenticated(channel) }
                }
            }
        }
        // This task belongs to the navigation container, not a pushed-away List.
        .task { await store.refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await store.restoreSnapshot() } }
        }
        .onChange(of: store.accountScope) { _ in
            endSelection()
            noteTarget = nil
            showNoteEditor = false
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("已选 \(selection.count) 个").font(.subheadline.weight(.semibold))
                Button("清空") { selection.clear() }
                    .font(.caption)
                    .disabled(selection.count == 0)
            }
            Spacer(minLength: 4)
            Menu {
                Button {
                    copyPickupCodes()
                } label: { Label("复制取件码", systemImage: "qrcode") }
                    .disabled(selectedCodes.isEmpty)
                Button(role: .destructive) { showArchiveConfirmation = true } label: {
                    Label("归档已签收", systemImage: "archivebox")
                }
                .disabled(archivableSelection.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("更多批量操作")
            Button {
                copySelection()
            } label: {
                Label("复制运单号", systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selection.count == 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func toggleVisibleSelection() {
        let numbers = visibleTrackingNumbers
        if allVisibleSelected {
            selection.remove(numbers)
        } else {
            selection.add(numbers)
        }
    }

    private func endSelection() {
        selection.clear()
        selecting = false
    }

    private func copySelection() {
        guard selection.count > 0 else { return }
        UIPasteboard.general.string = selection.clipboardText
        copiedCount = selection.count
        copiedKind = "运单号"
        endSelection()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showCopyConfirmation = true
    }

    private var selectedCodes: [String] {
        ParcelPresentation.selectedPickupCodes(selection.numbers, parcels: store.packages)
    }

    private var archivableSelection: Set<String> {
        ParcelPresentation.archivable(selection.numbers, parcels: store.packages)
    }

    private func copyPickupCodes() {
        let codes = selectedCodes
        guard !codes.isEmpty else { return }
        UIPasteboard.general.string = codes.joined(separator: "\n")
        copiedCount = codes.count
        copiedKind = "取件码"
        endSelection()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showCopyConfirmation = true
    }

    private func archiveSelection() {
        let numbers = archivableSelection
        guard !numbers.isEmpty else { return }
        hiddenRaw = hiddenSet.union(numbers).sorted().joined(separator: ",")
        endSelection()
    }

    private func note(for mailNo: String) -> String {
        guard !store.accountScope.isEmpty else { return "" }
        return notes[ParcelNotes.key(scope: store.accountScope, mailNo: mailNo)] ?? ""
    }

    private func editNote(_ mailNo: String) {
        guard !store.accountScope.isEmpty else { return }
        noteTarget = ParcelNotes.key(scope: store.accountScope, mailNo: mailNo)
        noteDraft = notes[noteTarget ?? ""] ?? ""
        showNoteEditor = true
    }

    private func saveNote() {
        guard let key = noteTarget, !store.accountScope.isEmpty,
              key.hasPrefix(store.accountScope + "|") else { return }
        let value = ParcelNotes.normalized(noteDraft)
        if value.isEmpty { notes.removeValue(forKey: key) } else { notes[key] = value }
        ParcelNotes.save(notes)
        noteTarget = nil
    }

    private func selectionRow<Content: View>(_ mailNo: String, @ViewBuilder content: () -> Content) -> some View {
        let checked = selection.contains(mailNo)
        return Button {
            selection.toggle(mailNo)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                content()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!TrackingNumberSelection.isSelectable(mailNo))
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityHint(checked ? "取消选择运单号" : "选择运单号")
    }

    private func reauthenticated(_ channel: PackageStore.Channel) {
        Task { await store.accountDidChange(channel) }
    }

    private func isExpired(_ tab: Tab) -> Bool {
        switch tab {
        case .taobao: return store.accountStates[.cainiao] == .expired
        case .zto: return store.accountStates[.zto] == .expired
        case .yto: return store.accountStates[.yto] == .expired
        default: return false
        }
    }

    private func accountChannel(_ account: ParcelAccountSource?) -> PackageStore.Channel? {
        switch account {
        case .cainiao: return .cainiao
        case .zto: return .zto
        case .yto: return .yto
        default: return nil
        }
    }

    private func accountParcels(_ account: ParcelAccountSource) -> [ParcelItem] {
        filtered.filter { account.matches($0) }
    }

    private func accountEmptyTitle(_ account: ParcelAccountSource) -> String {
        let channel: PackageStore.Channel
        switch account {
        case .cainiao: channel = .cainiao
        case .zto: channel = .zto
        case .yto: channel = .yto
        case .unknown: return "暂无匹配包裹"
        }
        guard let state = store.accountStates[channel] else { return "正在检查账号" }
        switch state {
        case .notLoggedIn: return "尚未登录此平台"
        case .expired: return "登录已过期，请重新登录"
        case .saved: return "凭据待验证，请同步"
        case .failed: return "同步失败，请重试"
        case .verified: return "暂无匹配包裹"
        }
    }

    @ViewBuilder
    private func accountSection(_ account: ParcelAccountSource) -> some View {
        let items = accountParcels(account)
        let received = items.filter { $0.isSentParcel != true }
        let sent = items.filter { $0.isSentParcel == true }
        let message = accountEmptyTitle(account)
        // Cached parcels remain the primary content even if the account has expired.
        // Only show an inline account action when there is no matching parcel to browse.
        if !store.isLoading && items.isEmpty {
            Section {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let channel = accountChannel(account), store.accountStates[channel] == .expired {
                    Button {
                        loginChannel = channel
                    } label: {
                        Label("重新登录" + channel.title, systemImage: "arrow.right.circle")
                    }
                } else if let channel = accountChannel(account), store.accountStates[channel] == .notLoggedIn {
                    Button {
                        loginChannel = channel
                    } label: {
                        Label("登录" + channel.title, systemImage: "person.crop.circle")
                    }
                }
            }
        }
        section("待取件", received.filter { $0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time })
        section("运输中", received.filter { !$0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time })
        section("已签收", received.filter { $0.isSigned }.sorted { $0.signedDate > $1.signedDate })
        section("我寄出的", sent.sorted { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) })
    }

    @ViewBuilder
    private var manualSection: some View {
        let items = { _ = manualVersion; return ManualStore.load() }()
        if items.isEmpty {
            Section("手动查询") {
                Text("在快递查询里查成功的单号会自动加到这里")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section("手动查询（\(items.count)）") {
                Button {
                    Task { await refreshManual(items) }
                } label: {
                    if refreshingManual {
                        HStack { ProgressView(); Text("刷新中…") }
                    } else {
                        Label("全部刷新", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(refreshingManual)
                ForEach(items) { item in
                    if selecting {
                        selectionRow(item.mailNo) { manualRow(item) }
                    } else {
                        NavigationLink {
                            QueryView(initialMailNo: item.mailNo, onSaved: { manualVersion += 1 })
                        } label: {
                            manualRow(item)
                        }
                        .contextMenu {
                            Button {
                                selecting = true
                                selection.add([item.mailNo])
                            } label: {
                                Label("多选运单号", systemImage: "checkmark.circle")
                            }
                            ParcelCopyButton(title: "复制运单号", value: item.mailNo)
                            ParcelCopyButton(title: "复制快递公司", value: item.company)
                            ParcelCopyButton(title: "复制物流信息", value: item.latest)
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                ManualStore.remove(mailNo: item.mailNo)
                                manualVersion += 1
                            }
                        }
                    }
                }
            }
        }
    }

    private func manualRow(_ item: ManualParcel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.mailNo).font(.headline).monospaced()
                Spacer()
                if !item.status.isEmpty {
                    Text(item.status).font(.subheadline.bold()).foregroundStyle(.blue)
                }
            }
            HStack(spacing: 6) {
                if !item.company.isEmpty { Text(item.company) }
                Text(item.updatedAt, style: .relative)
            }
            .font(.caption).foregroundStyle(.secondary)
            if !item.latest.isEmpty {
                Text(item.latest).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func refreshManual(_ items: [ManualParcel]) async {
        refreshingManual = true
        defer { refreshingManual = false; manualVersion += 1 }
        for item in items {
            do {
                try Task.checkCancellation()
                let r = try await MtopClient.shared.traceDetailed(mailNo: item.mailNo)
                try Task.checkCancellation()
                if !r.nodes.isEmpty {
                    ManualStore.upsert(ManualParcel(
                        mailNo: item.mailNo, company: r.company.isEmpty ? item.company : r.company,
                        status: r.status.isEmpty ? item.status : r.status,
                        latest: r.nodes.first?.text ?? "", updatedAt: Date()))
                }
            } catch {
                if Task.isCancelled || RequestCancellation.isCancellation(error) { return }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ParcelItem]) -> some View {
        if !items.isEmpty {
            if title == "待取件" && groupPickupByStation {
                ForEach(ParcelPresentation.stationGroups(items)) { group in
                    Section("\(group.id)（\(group.parcels.count)）") {
                        parcelRows(group.parcels)
                    }
                }
            } else {
                Section("\(title)（\(items.count)）") {
                    parcelRows(items)
                }
            }
        }
    }

    @ViewBuilder
    private func parcelRows(_ items: [ParcelItem]) -> some View {
        ForEach(items) { pkg in
            if selecting {
                selectionRow(pkg.mailNo) { ParcelSummaryRow(parcel: pkg, note: note(for: pkg.mailNo)) }
            } else {
                NavigationLink(value: pkg) { ParcelSummaryRow(parcel: pkg, note: note(for: pkg.mailNo)) }
                    .contextMenu {
                        Button {
                            selecting = true
                            selection.add([pkg.mailNo])
                        } label: { Label("多选运单号", systemImage: "checkmark.circle") }
                        Button { editNote(pkg.mailNo) } label: {
                            Label("编辑备注", systemImage: "square.and.pencil")
                        }
                        .disabled(store.accountScope.isEmpty)
                        ParcelCopyMenu(parcel: pkg)
                        if pkg.isSigned {
                            Button {
                                hiddenRaw = hiddenSet.union([pkg.mailNo]).sorted().joined(separator: ",")
                            } label: { Label("归档隐藏", systemImage: "archivebox") }
                        }
                    }
            }
        }
    }

}

struct PackageDetailView: View {
    let parcel: ParcelItem
    var usesJD: Bool = false
    @State private var nodes: [TraceNode] = []
    @State private var loading = true
    @State private var error: String?
    @State private var extraPickupCode = ""
    @State private var extraStation = ""
    @State private var extraStationAddress = ""

    private var displayPickupCode: String {
        parcel.pickupCode.isEmpty ? extraPickupCode : parcel.pickupCode
    }
    private var displayStation: String {
        parcel.station.isEmpty ? extraStation : parcel.station
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        ParcelBadge(title: ParcelAppearance.statusTitle(parcel),
                                    color: ParcelAppearance.statusColor(parcel),
                                    symbol: ParcelAppearance.statusIcon(parcel))
                        Spacer()
                        if parcel.isFriend { ParcelBadge(title: "亲友件", color: .purple) }
                        if parcel.isSentParcel == true { ParcelBadge(title: "寄件", color: .orange) }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ParcelThumbnail(parcel: parcel, size: 62)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(parcel.title.isEmpty ? (parcel.company.isEmpty ? "快递包裹" : parcel.company + "包裹") : parcel.title)
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            if !parcel.company.isEmpty {
                                Text(parcel.company).font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let shop = parcel.shopName, !shop.isEmpty {
                                Label(shop, systemImage: "storefront").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack {
                        Text(parcel.mailNo).font(.subheadline.monospaced()).textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button {
                            UIPasteboard.general.string = parcel.mailNo
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("复制运单号")
                    }
                    if !parcel.route.isEmpty {
                        Label(parcel.route, systemImage: "arrow.left.arrow.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if parcel.isSigned, !parcel.signedDate.isEmpty {
                        Label("签收 · " + parcel.signedDate, systemImage: "clock")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !parcel.isSigned && (!displayPickupCode.isEmpty || parcel.codeHidden || !displayStation.isEmpty) {
                        VStack(alignment: .leading, spacing: 6) {
                            if !displayPickupCode.isEmpty {
                                HStack {
                                    Label("取件码", systemImage: "qrcode").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(displayPickupCode).font(.title2.bold().monospaced())
                                        .contextMenu { ParcelCopyButton(title: "复制取件码", value: displayPickupCode) }
                                }
                            } else if parcel.codeHidden {
                                Text("取件码见短信 / 菜鸟 App").font(.subheadline)
                            }
                            if !displayStation.isEmpty { Text(displayStation).font(.caption) }
                        }
                        .foregroundStyle(.green)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.vertical, 5)
                .contextMenu { ParcelCopyMenu(parcel: parcel) }
            }

            Section("物流轨迹") {
                if loading {
                    HStack { ProgressView(); Text("正在获取物流轨迹…").font(.subheadline) }
                } else if !nodes.isEmpty {
                    ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                        ParcelTraceRow(node: node, isFirst: index == 0, isLast: index == nodes.count - 1)
                            .listRowSeparator(.hidden)
                    }
                } else if let error {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                    Button("重新加载") {
                        Task {
                            loading = true
                            self.error = nil
                            await loadTrace()
                            loading = false
                        }
                    }
                } else {
                    Text("暂无轨迹").font(.subheadline).foregroundStyle(.secondary)
                }
            }

            Section("包裹信息") {
                CopyableParcelField("店铺", value: parcel.shopName ?? "")
                CopyableParcelField("寄件方", value: parcel.senderName ?? "")
                CopyableParcelField("收件人", value: parcel.receiver)
                CopyableParcelField("绑定备注", value: parcel.bindingRemark ?? "")
                CopyableParcelField("收件号码", value: parcel.receiverPhone ?? "")
                CopyableParcelField("数据来源", value: parcel.carrierSource ?? "")
                CopyableParcelField("电商来源", value: parcel.sourceDesc)
                if parcel.goodsNum > 0 { LabeledContent("件数", value: "\(parcel.goodsNum)").font(.subheadline) }
                CopyableParcelField("订单创建时间", value: parcel.orderCreatedAt ?? "")
                CopyableParcelField("揽收时间", value: parcel.consignDate)
                if !parcel.isSigned { CopyableParcelField("送达相关时间", value: parcel.eta) }
                CopyableParcelField("签收时间", value: parcel.signedDate)
            }
            Section("配送与联系") {
                CopyableParcelField("驿站", value: displayStation)
                CopyableParcelField("驿站地址", value: parcel.stationAddress ?? extraStationAddress)
                CopyableParcelField("驿站营业", value: parcel.officeTime)
                CopyableParcelField("详细地址", value: parcel.detailAddress)
                CopyableParcelField("快递员姓名", value: parcel.courierName ?? "")
                if !parcel.postmanMobile.isEmpty, let url = URL(string: "tel:\(parcel.postmanMobile)") {
                    LabeledContent("快递员电话") {
                        Link(parcel.postmanMobile, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制快递员电话", value: parcel.postmanMobile) }
                    }.font(.subheadline)
                }
                if !parcel.stationPhone.isEmpty, let url = URL(string: "tel:\(parcel.stationPhone)") {
                    LabeledContent("驿站电话") {
                        Link(parcel.stationPhone, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone) }
                    }.font(.subheadline)
                }
                if !parcel.coordinate.isEmpty, let url = URL(string: "https://maps.apple.com/?q=\(parcel.coordinate)") {
                    LabeledContent("订单关联坐标") {
                        Link(parcel.coordinate, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制订单关联坐标", value: parcel.coordinate) }
                    }.font(.subheadline)
                }
                if let coordinate = parcel.stationCoordinate, let url = URL(string: "https://maps.apple.com/?q=\(coordinate)") {
                    LabeledContent("驿站坐标") {
                        Link(coordinate, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制驿站坐标", value: coordinate) }
                    }.font(.subheadline)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ParcelAppearance.canvas)
        .navigationTitle("包裹详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadTrace()
            loading = false
        }
    }

    private func loadTrace() async {
        guard !Task.isCancelled else { return }
        let source = parcel.carrierSource ?? ""
        // 中通详情能补取件码/驿站，优先；失败再退菜鸟轨迹。
        if source.contains("中通") {
            do {
                let detail = try await ZTOClient.shared.detail(mailNo: parcel.mailNo)
                guard !Task.isCancelled else { return }
                extraPickupCode = detail.pickupCode
                extraStation = detail.station
                extraStationAddress = detail.stationAddress
                if !detail.nodes.isEmpty {
                    nodes = detail.nodes
                    return
                }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
            do {
                let trace = try await ZTOClient.shared.trace(mailNo: parcel.mailNo)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty { nodes = trace; error = nil; return }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            }
        }
        if source.contains("圆通") {
            do {
                let trace = try await YTOClient.shared.trace(mailNo: parcel.mailNo)
                guard !Task.isCancelled else { return }
                if !trace.isEmpty {
                    nodes = trace
                    error = nil
                    return
                }
            } catch {
                guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
        do {
            let trace: [TraceNode]
            if usesJD {
                trace = try await JDClient.shared.trace(mailNo: parcel.mailNo)
            } else {
                trace = try await MtopClient.shared.trace(mailNo: parcel.mailNo)
            }
            guard !Task.isCancelled else { return }
            nodes = trace
            if !nodes.isEmpty { error = nil }
        } catch {
            guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            if nodes.isEmpty {
                self.error = (error as? MtopError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

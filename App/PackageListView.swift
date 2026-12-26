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
    @State private var manualParcels: [ManualParcel] = ManualStore.load()
    @State private var hiddenSet: Set<String> = []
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
        case all = "全部"
        case taobao = "淘宝", jd = "京东", pdd = "拼多多", sf = "顺丰", fc = "丰巢"
        case zto = "中通", yto = "圆通", mi = "小米", hw = "华为"
        case arrived = "待取", transit = "运输", signed = "签收", friend = "亲友", sent = "寄件", manual = "手动"

        var id: String { rawValue }

        static let platformTabs: [Tab] = [.all, .taobao, .jd, .pdd, .sf, .fc, .zto, .yto, .mi, .hw]
        static let categoryTabs: [Tab] = [.arrived, .transit, .signed, .friend, .sent, .manual]

        var accountSource: ParcelAccountSource? {
            switch self {
            case .taobao: return .cainiao
            case .jd: return .jd
            case .pdd: return .pdd
            case .sf: return .sf
            case .fc: return .fc
            case .zto: return .zto
            case .yto: return .yto
            case .mi: return .mi
            case .hw: return .hw
            default: return nil
            }
        }

        var channel: PackageStore.Channel? {
            switch self {
            case .taobao: return .cainiao
            case .jd: return .jd
            case .pdd: return .pdd
            case .sf: return .sf
            case .fc: return .fc
            case .zto: return .zto
            case .yto: return .yto
            case .mi: return .mi
            case .hw: return .hw
            default: return nil
            }
        }
    }

    /// 每次渲染仅计算一次搜索、筛选、分组与排序，避免在 Tab 计数与列表间重复计算。
    private struct ListSnapshot {
        let searchResults: [ParcelItem]
        let filtered: [ParcelItem]
        let arrived: [ParcelItem]
        let inTransit: [ParcelItem]
        let signed: [ParcelItem]
        let friend: [ParcelItem]
        let sentParcels: [ParcelItem]
        let byAccount: [ParcelAccountSource: [ParcelItem]]
        let manualCount: Int

        func count(_ t: Tab) -> Int {
            switch t {
            case .all: return arrived.count + inTransit.count + signed.count + sentParcels.count
            case .arrived: return arrived.count
            case .transit: return inTransit.count
            case .signed: return signed.count
            case .friend: return friend.count
            case .sent: return sentParcels.count
            case .manual: return manualCount
            default:
                if let account = t.accountSource {
                    return byAccount[account]?.count ?? 0
                }
                return 0
            }
        }

        func visibleTrackingNumbers(for tab: Tab, manualParcels: [ManualParcel]) -> [String] {
            let items: [ParcelItem]
            switch tab {
            case .all: items = arrived + inTransit + signed + sentParcels
            case .arrived: items = arrived
            case .transit: items = inTransit
            case .signed: items = signed
            case .friend: items = friend
            case .sent: items = sentParcels
            case .manual:
                return manualParcels.map(\.mailNo).filter(TrackingNumberSelection.isSelectable)
            default:
                if let account = tab.accountSource {
                    let parcels = byAccount[account] ?? []
                    let received = parcels.filter { $0.isSentParcel != true }
                    items = received.filter { $0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
                        + received.filter { !$0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
                        + received.filter { $0.isSigned }.sorted { $0.signedSortKey > $1.signedSortKey }
                        + parcels.filter { $0.isSentParcel == true }.sorted { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) }
                } else {
                    items = []
                }
            }
            return items.map(\.mailNo).filter(TrackingNumberSelection.isSelectable)
        }
    }

    private func isArchived(_ parcel: ParcelItem) -> Bool {
        guard parcel.isSigned else { return false }
        let mailKey = ParcelArchives.normalized(parcel.mailNo)
        let idKey = ParcelArchives.normalized(parcel.id)
        return (!mailKey.isEmpty && hiddenSet.contains(mailKey)) || (!idKey.isEmpty && hiddenSet.contains(idKey))
    }

    private func makeSnapshot() -> ListSnapshot {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = store.packages.filter { !isArchived($0) }
        let searchResults: [ParcelItem]
        if keyword.isEmpty {
            searchResults = visible
        } else {
            searchResults = visible.filter {
                [$0.mailNo, $0.displayTrackingNumber, $0.title, $0.company, $0.pickupCode,
                 $0.station, $0.receiverDisplay, $0.sourceDesc, $0.route,
                 $0.shopName ?? "", $0.senderName ?? "", $0.carrierSource ?? "", note(for: $0)]
                    .contains { $0.localizedCaseInsensitiveContains(keyword) }
            }
        }
        let filtered = parcelFilter.isEmpty ? searchResults : searchResults.filter { parcelFilter.matches($0) }
        let received = filtered.filter { $0.isSentParcel != true }
        let arrived = received.filter { $0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
        let inTransit = received.filter { !$0.isArrived && !$0.isSigned }.sorted { $0.time > $1.time }
        let signed = received.filter { $0.isSigned }.sorted { $0.signedSortKey > $1.signedSortKey }
        let friend = received.filter { $0.isFriend }.sorted { lhs, rhs in
            if lhs.isSigned != rhs.isSigned { return !lhs.isSigned }
            let lt = lhs.isSigned ? lhs.signedSortKey : lhs.time
            let rt = rhs.isSigned ? rhs.signedSortKey : rhs.time
            return lt > rt
        }
        let sentParcels = filtered.filter { $0.isSentParcel == true }
            .sorted { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) }
        var byAccount: [ParcelAccountSource: [ParcelItem]] = [:]
        for parcel in filtered {
            for source in ParcelAccountSource.sources(for: parcel) {
                byAccount[source, default: []].append(parcel)
            }
        }
        return ListSnapshot(
            searchResults: searchResults,
            filtered: filtered,
            arrived: arrived,
            inTransit: inTransit,
            signed: signed,
            friend: friend,
            sentParcels: sentParcels,
            byAccount: byAccount,
            manualCount: manualParcels.count
        )
    }

    var body: some View {
        let view = makeSnapshot()
        let visibleNumbers = view.visibleTrackingNumbers(for: tab, manualParcels: manualParcels)
        let allVisibleSelected = !visibleNumbers.isEmpty && visibleNumbers.allSatisfy { selection.contains($0) }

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
                            let matchCount = tab.accountSource.map { view.byAccount[$0]?.count ?? 0 } ?? view.filtered.count
                            Label("已筛选 \(parcelFilter.count) 项 · \(matchCount) 件", systemImage: "line.3.horizontal.decrease.circle.fill")
                                .font(.subheadline)
                            Spacer()
                            Button("清除") { parcelFilter = ParcelFilter() }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                switch tab {
                case .all:
                    section("待取件", view.arrived)
                    section("运输中", view.inTransit)
                    section("已签收", view.signed)
                    section("我寄出的", view.sentParcels)
                case .arrived:
                    section("待取件", view.arrived)
                case .transit:
                    section("运输中", view.inTransit)
                case .signed:
                    section("已签收", view.signed)
                    if !hiddenSet.isEmpty {
                        Section {
                            Button("恢复已归档的 \(hiddenSet.count) 件") { clearArchived() }
                        }
                    }
                case .friend:
                    section("亲友件", view.friend)
                case .sent:
                    if view.sentParcels.isEmpty {
                        Section("寄件") {
                            Text("登录中通/圆通后，这里显示你寄出的包裹。点左上角「账号」登录。")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        section("我寄出的", view.sentParcels)
                    }
                    if !hiddenSet.isEmpty {
                        Section {
                            Button("恢复已归档的 \(hiddenSet.count) 件") { clearArchived() }
                        }
                    }
                case .manual:
                    manualSection
                default:
                    if let account = tab.accountSource {
                        accountSection(account, items: view.byAccount[account] ?? [])
                    }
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
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(Tab.platformTabs) { t in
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
                                            Text("\(view.count(t))").font(.caption2.monospacedDigit())
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .fixedSize()
                                        .background(tab == t ? ParcelAppearance.card : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                                        .foregroundStyle(tab == t ? Color.accentColor : Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                                    .accessibilityHint(isExpired(t) ? "历史包裹可查看，长按可重新登录" : "")
                                    .contextMenu {
                                        if let channel = t.channel {
                                            Button {
                                                loginChannel = channel
                                            } label: {
                                                Label((store.accountStates[channel]?.hasCredentials == true ? "重新登录" : "登录") + channel.title,
                                                      systemImage: "arrow.right.circle")
                                            }
                                        }
                                    }
                                    .id(t)
                                }
                            }
                            .padding(4)
                            .background(ParcelAppearance.muted, in: RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal, 16)
                        }
                        .onChange(of: tab) { value in
                            if Tab.platformTabs.contains(value) {
                                withAnimation { proxy.scrollTo(value, anchor: .center) }
                            }
                        }
                    }

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(Tab.categoryTabs) { t in
                                    Button {
                                        tab = t
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(t.rawValue)
                                            Text("\(view.count(t))").monospacedDigit()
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
                            if Tab.categoryTabs.contains(value) {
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
                        Button(allVisibleSelected ? "取消全选" : "全选") {
                            toggleVisibleSelection(visibleNumbers, allSelected: allVisibleSelected)
                        }
                        .disabled(visibleNumbers.isEmpty)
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
                            QueryView(onSaved: { reloadManual() })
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
                if tab != .manual && tab.accountSource == nil && view.count(tab) == 0 && !store.isLoading && store.errorMessage == nil {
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
                ParcelFilterView(parcels: view.searchResults.filter { tab.accountSource?.matches($0) ?? true }, draft: parcelFilter) { selection in
                    parcelFilter = selection
                    if tab.accountSource == nil { tab = .all }
                }
            }
            .sheet(isPresented: $showLogin) {
                AccountsView(store: store)
            }
            .sheet(item: $loginChannel) { channel in
                ChannelLoginSheet(channel: channel) { reauthenticated(channel) }
            }
        }
        // This task belongs to the navigation container, not a pushed-away List.
        .task { await store.refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await store.restoreSnapshot() } }
        }
        .onChange(of: store.accountScope) { scope in
            endSelection()
            noteTarget = nil
            showNoteEditor = false
            hiddenSet = ParcelArchives.load(scope: scope)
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

    private func toggleVisibleSelection(_ numbers: [String], allSelected: Bool) {
        if allSelected {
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

    private func archiveParcel(_ parcel: ParcelItem) {
        let key = ParcelArchives.normalized(parcel.mailNo.isEmpty ? parcel.id : parcel.mailNo)
        guard !key.isEmpty, !store.accountScope.isEmpty else { return }
        hiddenSet.insert(key)
        ParcelArchives.save(hiddenSet, scope: store.accountScope)
    }

    private func archiveSelection() {
        let numbers = archivableSelection
        guard !numbers.isEmpty, !store.accountScope.isEmpty else { return }
        hiddenSet.formUnion(numbers)
        ParcelArchives.save(hiddenSet, scope: store.accountScope)
        endSelection()
    }

    private func clearArchived() {
        hiddenSet.removeAll()
        ParcelArchives.save(hiddenSet, scope: store.accountScope)
    }

    private func noteKey(for parcel: ParcelItem) -> String {
        let identifier = parcel.mailNo.isEmpty ? parcel.id : parcel.mailNo
        return ParcelNotes.key(scope: store.accountScope, mailNo: identifier)
    }

    private func note(for parcel: ParcelItem) -> String {
        guard !store.accountScope.isEmpty else { return "" }
        return notes[noteKey(for: parcel)] ?? ""
    }

    private func editNote(_ parcel: ParcelItem) {
        guard !store.accountScope.isEmpty else { return }
        let key = noteKey(for: parcel)
        noteTarget = key
        noteDraft = notes[key] ?? ""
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

    private func reloadManual() {
        manualParcels = ManualStore.load()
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
        guard let channel = tab.channel else { return false }
        return store.accountStates[channel] == .expired
    }

    private func accountChannel(_ account: ParcelAccountSource?) -> PackageStore.Channel? {
        switch account {
        case .cainiao: return .cainiao
        case .jd: return .jd
        case .pdd: return .pdd
        case .sf: return .sf
        case .fc: return .fc
        case .zto: return .zto
        case .yto: return .yto
        case .mi: return .mi
        case .hw: return .hw
        default: return nil
        }
    }

    private func accountEmptyTitle(_ account: ParcelAccountSource) -> String {
        guard let channel = accountChannel(account) else { return "暂无匹配包裹" }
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
    private func accountSection(_ account: ParcelAccountSource, items: [ParcelItem]) -> some View {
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
        section("已签收", received.filter { $0.isSigned }.sorted { $0.signedSortKey > $1.signedSortKey })
        section("我寄出的", sent.sorted { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) })
    }

    @ViewBuilder
    private var manualSection: some View {
        if manualParcels.isEmpty {
            Section("手动查询") {
                Text("在快递查询里查成功的单号会自动加到这里")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section("手动查询（\(manualParcels.count)）") {
                Button {
                    Task { await refreshManual(manualParcels) }
                } label: {
                    if refreshingManual {
                        HStack { ProgressView(); Text("刷新中…") }
                    } else {
                        Label("全部刷新", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(refreshingManual)
                ForEach(manualParcels) { item in
                    if selecting {
                        selectionRow(item.mailNo) { manualRow(item) }
                    } else {
                        NavigationLink {
                            QueryView(initialMailNo: item.mailNo, onSaved: { reloadManual() })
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
                                reloadManual()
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
        defer { refreshingManual = false; reloadManual() }
        for item in items {
            do {
                try Task.checkCancellation()
                let upper = item.mailNo.uppercased()
                var company = item.company
                var status = item.status
                var nodes: [TraceNode] = []
                if upper.hasPrefix("JD"), (try? JDClient.accountIdentity()) != nil {
                    nodes = (try? await JDClient.shared.trace(mailNo: upper, orderId: nil, force: true)) ?? []
                    if !nodes.isEmpty && company.isEmpty { company = "京东快递" }
                } else if upper.hasPrefix("SF"), (try? SFClient.accountIdentity()) != nil {
                    nodes = (try? await SFClient.shared.trace(mailNo: upper, force: true)) ?? []
                    if !nodes.isEmpty && company.isEmpty { company = "顺丰速运" }
                }
                if nodes.isEmpty, await MtopClient.shared.accountIdentity() != nil {
                    let r = try await MtopClient.shared.traceDetailed(mailNo: upper, force: true)
                    nodes = r.nodes
                    if !r.company.isEmpty { company = r.company }
                    if !r.status.isEmpty { status = r.status }
                }
                if nodes.isEmpty {
                    if upper.hasPrefix("YT") {
                        nodes = (try? await YTOClient.shared.trace(mailNo: upper, force: true)) ?? []
                    } else {
                        nodes = (try? await ZTOClient.shared.trace(mailNo: upper, force: true)) ?? []
                    }
                }
                try Task.checkCancellation()
                if !nodes.isEmpty {
                    ManualStore.upsert(ManualParcel(
                        mailNo: item.mailNo, company: company, status: status,
                        latest: nodes.first?.text ?? "", updatedAt: Date()))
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
                selectionRow(pkg.mailNo) { ParcelSummaryRow(parcel: pkg, note: note(for: pkg)) }
            } else {
                NavigationLink(value: pkg) { ParcelSummaryRow(parcel: pkg, note: note(for: pkg)) }
                    .contextMenu {
                        if TrackingNumberSelection.isSelectable(pkg.mailNo) {
                            Button {
                                selecting = true
                                selection.add([pkg.mailNo])
                            } label: { Label("多选运单号", systemImage: "checkmark.circle") }
                        }
                        Button { editNote(pkg) } label: {
                            Label("编辑备注", systemImage: "square.and.pencil")
                        }
                        .disabled(store.accountScope.isEmpty)
                        ParcelCopyMenu(parcel: pkg)
                        if pkg.isSigned {
                            Button {
                                archiveParcel(pkg)
                            } label: { Label("归档隐藏", systemImage: "archivebox") }
                        }
                    }
            }
        }
    }
}

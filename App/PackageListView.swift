import SwiftUI
import UIKit

struct PackageListView: View {
    @StateObject private var store = PackageStore()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var categoryNamespace

    @State private var navPath = NavigationPath()
    @State private var showLogin = false
    @State private var loginChannel: PackageStore.Channel?
    @State private var search = ""
    @State private var parcelFilter = ParcelFilter()
    @State private var showFilters = false
    @State private var category: CategoryTab = .active
    @State private var selectedChannel: ChannelTab = .all
    @State private var snapshot = ListSnapshot.empty
    @State private var manualParcels: [ManualParcel] = ManualStore.load()
    @State private var hiddenSet: Set<String> = []
    @State private var refreshingManual = false
    @State private var selecting = false
    @State private var selection = TrackingNumberSelection()
    @State private var showCopyConfirmation = false
    @State private var copiedCount = 0
    @State private var copiedKind = "运单号"
    @AppStorage("groupPickupByStation") private var groupPickupByStation = false
    @AppStorage("compactParcelRows") private var compactParcelRows = false
    @State private var notes = ParcelNotes.load()
    @State private var noteTarget: String?
    @State private var noteDraft = ""
    @State private var showNoteEditor = false
    @State private var showArchiveConfirmation = false
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?

    private enum Route: Hashable {
        case query(String)
    }

    enum CategoryTab: String, CaseIterable, Identifiable {
        case active = "进行中"
        case all = "全部"
        case arrived = "待取"
        case transit = "运输"
        case signed = "签收"
        case friend = "亲友"
        case sent = "寄件"
        case manual = "手动"

        var id: String { rawValue }
    }

    enum ChannelTab: String, CaseIterable, Identifiable {
        case all = "全部渠道"
        case taobao = "淘宝"
        case jd = "京东"
        case pdd = "拼多多"
        case sf = "顺丰"
        case fc = "丰巢"
        case zto = "中通"
        case yto = "圆通"
        case mi = "小米"
        case hw = "华为"

        var id: String { rawValue }

        var accountSource: ParcelAccountSource? {
            switch self {
            case .all: return nil
            case .taobao: return .cainiao
            case .jd: return .jd
            case .pdd: return .pdd
            case .sf: return .sf
            case .fc: return .fc
            case .zto: return .zto
            case .yto: return .yto
            case .mi: return .mi
            case .hw: return .hw
            }
        }

        var channel: PackageStore.Channel? {
            switch self {
            case .all: return nil
            case .taobao: return .cainiao
            case .jd: return .jd
            case .pdd: return .pdd
            case .sf: return .sf
            case .fc: return .fc
            case .zto: return .zto
            case .yto: return .yto
            case .mi: return .mi
            case .hw: return .hw
            }
        }
    }

    /// 缓存筛选、分组与排序结果，仅在数据或筛选条件变化时重算，避免滚动/选择/提示条触发全量重排。
    private struct ListSnapshot {
        let searchResults: [ParcelItem]
        let filtered: [ParcelItem]
        let scoped: [ParcelItem]
        let arrived: [ParcelItem]
        let delivering: [ParcelItem]
        let inTransit: [ParcelItem]
        let signed: [ParcelItem]
        let friend: [ParcelItem]
        let sentParcels: [ParcelItem]
        let arrivedStationGroups: [StationParcelGroup]
        let byAccountTotal: [ParcelAccountSource: Int]
        let byAccountByCategory: [CategoryTab: [ParcelAccountSource: Int]]
        let filteredCountByCategory: [CategoryTab: Int]
        let manualCount: Int

        static let empty = ListSnapshot(
            searchResults: [],
            filtered: [],
            scoped: [],
            arrived: [],
            delivering: [],
            inTransit: [],
            signed: [],
            friend: [],
            sentParcels: [],
            arrivedStationGroups: [],
            byAccountTotal: [:],
            byAccountByCategory: [:],
            filteredCountByCategory: [:],
            manualCount: 0
        )

        var activeCount: Int { arrived.count + delivering.count + inTransit.count }
        var transitCount: Int { delivering.count + inTransit.count }
        var totalCount: Int { activeCount + signed.count + sentParcels.count }

        func categoryCount(_ tab: CategoryTab) -> Int {
            switch tab {
            case .active: return activeCount
            case .all: return totalCount
            case .arrived: return arrived.count
            case .transit: return transitCount
            case .signed: return signed.count
            case .friend: return friend.count
            case .sent: return sentParcels.count
            case .manual: return manualCount
            }
        }

        func channelCount(_ tab: ChannelTab, for category: CategoryTab) -> Int {
            switch tab {
            case .all:
                return filteredCountByCategory[category] ?? 0
            default:
                guard let source = tab.accountSource else { return 0 }
                if category == .all {
                    return byAccountTotal[source] ?? 0
                }
                return byAccountByCategory[category]?[source] ?? 0
            }
        }

        func channelTotalCount(_ tab: ChannelTab) -> Int {
            guard let source = tab.accountSource else { return filtered.count }
            return byAccountTotal[source] ?? 0
        }

        func visibleTrackingNumbers(for category: CategoryTab, manualParcels: [ManualParcel]) -> [String] {
            if category == .manual {
                return manualParcels.map(\.mailNo).filter(TrackingNumberSelection.isSelectable)
            }
            let items: [ParcelItem]
            switch category {
            case .active: items = arrived + delivering + inTransit
            case .all: items = arrived + delivering + inTransit + signed + sentParcels
            case .arrived: items = arrived
            case .transit: items = delivering + inTransit
            case .signed: items = signed
            case .friend: items = friend
            case .sent: items = sentParcels
            case .manual: items = []
            }
            return items.map(\.mailNo).filter(TrackingNumberSelection.isSelectable)
        }
    }

    private func isArchived(_ parcel: ParcelItem, isSigned: Bool) -> Bool {
        guard isSigned else { return false }
        let mailKey = ParcelArchives.normalized(parcel.mailNo)
        let idKey = ParcelArchives.normalized(parcel.id)
        return (!mailKey.isEmpty && hiddenSet.contains(mailKey)) || (!idKey.isEmpty && hiddenSet.contains(idKey))
    }

    private func recomputeSnapshot() {
        snapshot = makeSnapshot()
    }

    private func makeSnapshot() -> ListSnapshot {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = store.packages.filter { !isArchived($0, isSigned: $0.isSigned) }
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
        let scoped: [ParcelItem]
        if let account = selectedChannel.accountSource {
            scoped = filtered.filter { account.matches($0) }
        } else {
            scoped = filtered
        }

        var arrived: [ParcelItem] = []
        var delivering: [ParcelItem] = []
        var inTransit: [ParcelItem] = []
        var signed: [ParcelItem] = []
        var friend: [ParcelItem] = []
        var sentParcels: [ParcelItem] = []

        for parcel in scoped {
            if parcel.isSentParcel == true {
                sentParcels.append(parcel)
                continue
            }
            let isSigned = parcel.isSigned
            if parcel.isFriend { friend.append(parcel) }
            if isSigned {
                signed.append(parcel)
            } else if parcel.isArrived {
                arrived.append(parcel)
            } else if parcel.isDelivering {
                delivering.append(parcel)
            } else {
                inTransit.append(parcel)
            }
        }

        arrived.sort { $0.time > $1.time }
        delivering.sort { $0.time > $1.time }
        inTransit.sort { $0.time > $1.time }
        signed.sort { $0.signedSortKey > $1.signedSortKey }
        friend.sort { lhs, rhs in
            let ls = lhs.isSigned
            let rs = rhs.isSigned
            if ls != rs { return !ls }
            let lt = ls ? lhs.signedSortKey : lhs.time
            let rt = rs ? rhs.signedSortKey : rhs.time
            return lt > rt
        }
        sentParcels.sort { max($0.time, $0.consignDate) > max($1.time, $1.consignDate) }

        var byAccountTotal: [ParcelAccountSource: Int] = [:]
        var byAccountByCategory: [CategoryTab: [ParcelAccountSource: Int]] = [:]
        var filteredCountByCategory: [CategoryTab: Int] = [.all: filtered.count]

        for parcel in filtered {
            let sources = ParcelAccountSource.sources(for: parcel)
            let isSent = parcel.isSentParcel == true
            var matchingTabs: [CategoryTab] = []
            if isSent {
                matchingTabs.append(.sent)
            } else {
                let isSigned = parcel.isSigned
                if parcel.isFriend { matchingTabs.append(.friend) }
                if isSigned {
                    matchingTabs.append(.signed)
                } else {
                    matchingTabs.append(.active)
                    if parcel.isArrived {
                        matchingTabs.append(.arrived)
                    } else {
                        matchingTabs.append(.transit)
                    }
                }
            }
            for tab in matchingTabs {
                filteredCountByCategory[tab, default: 0] += 1
            }
            for source in sources {
                byAccountTotal[source, default: 0] += 1
                for tab in matchingTabs {
                    byAccountByCategory[tab, default: [:]][source, default: 0] += 1
                }
            }
        }

        let arrivedStationGroups = groupPickupByStation ? ParcelPresentation.stationGroups(arrived) : []

        return ListSnapshot(
            searchResults: searchResults,
            filtered: filtered,
            scoped: scoped,
            arrived: arrived,
            delivering: delivering,
            inTransit: inTransit,
            signed: signed,
            friend: friend,
            sentParcels: sentParcels,
            arrivedStationGroups: arrivedStationGroups,
            byAccountTotal: byAccountTotal,
            byAccountByCategory: byAccountByCategory,
            filteredCountByCategory: filteredCountByCategory,
            manualCount: manualParcels.count
        )
    }

    var body: some View {
        let view = snapshot
        let visibleNumbers = selecting ? view.visibleTrackingNumbers(for: category, manualParcels: manualParcels) : []
        let allVisibleSelected = selecting && !visibleNumbers.isEmpty && visibleNumbers.allSatisfy { selection.contains($0) }

        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                // 让筛选栏独立布局，避免下拉和切换分类时改变列表的顶部 inset。
                stickyFilterHeader(view)
                    .fixedSize(horizontal: false, vertical: true)
                packageFeed(view)
            }
            .background(ParcelAppearance.canvas.ignoresSafeArea())
            .navigationTitle("我的快递")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ParcelItem.self) { pkg in
                PackageDetailView(parcel: pkg)
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .query(let initial):
                    QueryView(initialMailNo: initial, onSaved: { reloadManual() })
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "运单号 / 商品 / 店铺 / 收件人")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { selectionBar }
            }
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    CopyToastBanner(message: toastMessage)
                        .padding(.bottom, selecting ? 88 : 22)
                        .padding(.horizontal, 20)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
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
                            HStack(spacing: 5) {
                                Image(systemName: "person.crop.circle")
                                    .font(.body)
                                Text("账号")
                                    .font(.subheadline.weight(.semibold))
                                if !store.expiredChannels.isEmpty {
                                    Circle()
                                        .fill(ParcelAppearance.statusAmber)
                                        .frame(width: 7, height: 7)
                                }
                            }
                        }
                        .accessibilityLabel(store.expiredChannels.isEmpty ? "账号管理" : "账号管理，有 \(store.expiredChannels.count) 个平台登录过期")
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            navPath.append(Route.query(""))
                        } label: {
                            Image(systemName: "doc.text.magnifyingglass")
                        }
                        .accessibilityLabel("手动查单")
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showFilters = true
                        } label: {
                            Image(systemName: parcelFilter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                                .foregroundStyle(parcelFilter.isEmpty ? Color.primary : ParcelAppearance.brand)
                        }
                        .accessibilityLabel(parcelFilter.isEmpty ? "筛选包裹" : "筛选包裹，已选 \(parcelFilter.count) 项")
                        .disabled(category == .manual)
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                selecting = true
                            }
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .accessibilityLabel("多选运单号")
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
            .sheet(isPresented: $showFilters) {
                ParcelFilterView(
                    parcels: view.searchResults.filter { selectedChannel.accountSource?.matches($0) ?? true },
                    draft: parcelFilter
                ) { selection in
                    parcelFilter = selection
                    category = .all
                }
            }
            .sheet(isPresented: $showLogin) {
                AccountsView(store: store)
            }
            .sheet(item: $loginChannel) { channel in
                ChannelLoginSheet(channel: channel) { reauthenticated(channel) }
            }
        }
        // This task belongs to the navigation container, not a pushed-away ScrollView.
        .onAppear { recomputeSnapshot() }
        .task { await store.refresh() }
        .onChange(of: store.packages) { _ in recomputeSnapshot() }
        .onChange(of: search) { _ in recomputeSnapshot() }
        .onChange(of: parcelFilter) { _ in recomputeSnapshot() }
        .onChange(of: selectedChannel) { _ in recomputeSnapshot() }
        .onChange(of: hiddenSet) { _ in recomputeSnapshot() }
        .onChange(of: notes) { _ in recomputeSnapshot() }
        .onChange(of: manualParcels) { _ in recomputeSnapshot() }
        .onChange(of: groupPickupByStation) { _ in recomputeSnapshot() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await store.restoreSnapshot() } }
        }
        .onChange(of: store.accountScope) { scope in
            endSelection()
            noteTarget = nil
            showNoteEditor = false
            hiddenSet = ParcelArchives.load(scope: scope)
            recomputeSnapshot()
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
    }

    @ViewBuilder
    private func packageFeed(_ view: ListSnapshot) -> some View {
        let feed = ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 12) {
                // 1. Sync Error Banner
                if let message = store.errorMessage, category != .manual {
                    syncErrorBanner(message)
                }

                // 2. Active Filter Pill Bar
                if category != .manual && !parcelFilter.isEmpty {
                    activeFilterBar(matchCount: view.scoped.count)
                }

                // 3. Glance Overview & Live Sync Bar (when browsing connected accounts)
                if category != .manual && store.hasAccount {
                    if (category == .active || category == .all) && search.isEmpty && parcelFilter.isEmpty {
                        overviewGlanceBar(view)
                    }
                    syncStatusBar
                }

                // 4. Onboarding Card when no account connected yet
                if store.accountStatusLoaded && !store.hasAccount && category != .manual {
                    ParcelEmptyCard(
                        symbol: "shippingbox.fill",
                        title: "连接你的快递账号",
                        message: "统一追踪淘宝、京东、拼多多、顺丰、丰巢、中通、圆通等 9 大渠道，凭据仅保存于本机。",
                        tint: ParcelAppearance.brand,
                        actionTitle: "去连接账号",
                        actionSymbol: "person.crop.circle.badge.plus"
                    ) {
                        showLogin = true
                    }
                } else {
                    // 5. Main Content Feed
                    feedContent(view)
                }
            }
            .padding(.horizontal, ParcelAppearance.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, selecting ? 24 : 32)
        }
        .refreshable { await requestListRefresh() }

        if #available(iOS 16.4, *) {
            feed.scrollBounceBehavior(.always, axes: .vertical)
        } else {
            feed
        }
    }

    // 下拉控件只负责触发，进度由列表内的同步栏显示，慢渠道不会撑住列表顶部。
    @MainActor
    private func requestListRefresh() {
        if category == .manual {
            let items = manualParcels
            Task { await refreshManual(items) }
        } else {
            Task { await store.refresh() }
        }
    }

    // MARK: - Sticky Top Navigation Header

    private func stickyFilterHeader(_ view: ListSnapshot) -> some View {
        VStack(spacing: 0) {
            // Row 1: Primary Category Underline Tabs
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(CategoryTab.allCases) { tab in
                            let active = category == tab
                            let count = view.categoryCount(tab)
                            Button {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                    category = tab
                                }
                                UISelectionFeedbackGenerator().selectionChanged()
                            } label: {
                                VStack(spacing: 6) {
                                    HStack(spacing: 4) {
                                        Text(tab.rawValue)
                                            .font(.subheadline.weight(active ? .semibold : .medium))
                                            .lineLimit(1)
                                            .fixedSize()
                                        if count > 0 || active {
                                            Text("\(count)")
                                                .font(.caption2.weight(.semibold).monospacedDigit())
                                                .lineLimit(1)
                                                .fixedSize()
                                                .foregroundStyle(active ? ParcelAppearance.brand : Color.secondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    active ? ParcelAppearance.brandSoft : ParcelAppearance.muted,
                                                    in: Capsule()
                                                )
                                        }
                                    }
                                    .foregroundStyle(active ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 8)

                                    ZStack {
                                        Color.clear.frame(height: 2.5)
                                        if active {
                                            Capsule()
                                                .fill(ParcelAppearance.brand)
                                                .frame(height: 2.5)
                                                .padding(.horizontal, 8)
                                                .matchedGeometryEffect(id: "activeCategoryBar", in: categoryNamespace)
                                        }
                                    }
                                }
                                .fixedSize()
                                .frame(minHeight: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .accessibilityLabel("\(tab.rawValue)，\(count) 件")
                            .id(tab)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .onChange(of: category) { value in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo(value, anchor: .center)
                    }
                }
            }

            // Row 2: Compact Composable Channel Filter Strip (hidden in Manual tab)
            if category != .manual {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(ChannelTab.allCases) { item in
                                let active = selectedChannel == item
                                let count = view.channelCount(item, for: category)
                                let expired = isExpired(item)
                                Button {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                        if selectedChannel == item && item != .all {
                                            selectedChannel = .all
                                        } else {
                                            selectedChannel = item
                                        }
                                    }
                                    UISelectionFeedbackGenerator().selectionChanged()
                                } label: {
                                    HStack(spacing: 5) {
                                        if let ch = item.channel {
                                            if expired {
                                                Image(systemName: "exclamationmark.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(active ? Color.white : ParcelAppearance.statusAmber)
                                                    .accessibilityHidden(true)
                                            } else {
                                                Circle()
                                                    .fill(active ? Color.white.opacity(0.9) : ParcelAppearance.channelColor(ch))
                                                    .frame(width: 6, height: 6)
                                                    .accessibilityHidden(true)
                                            }
                                        }
                                        Text(item.rawValue)
                                            .font(.caption.weight(active ? .semibold : .medium))
                                            .lineLimit(1)
                                            .fixedSize()
                                        if item != .all && count > 0 {
                                            Text("\(count)")
                                                .font(.caption2.weight(.semibold).monospacedDigit())
                                                .lineLimit(1)
                                                .fixedSize()
                                                .opacity(active ? 0.9 : 0.72)
                                        }
                                    }
                                    .foregroundStyle(active ? Color.white : (count > 0 || item == .all || expired ? Color.primary : Color.secondary))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(
                                        active ? ParcelAppearance.brandButton : ParcelAppearance.card,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(active ? Color.clear : (expired ? ParcelAppearance.statusAmberBorder : ParcelAppearance.cardBorder), lineWidth: 0.75)
                                    )
                                    .fixedSize()
                                    .frame(minHeight: 34)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .accessibilityLabel(expired ? "\(item.rawValue)，登录过期，\(count) 件" : "\(item.rawValue)，\(count) 件")
                                .accessibilityHint(expired ? "历史包裹可查看，长按可重新登录" : "")
                                .contextMenu {
                                    if let channel = item.channel {
                                        Button {
                                            loginChannel = channel
                                        } label: {
                                            Label(
                                                (store.accountStates[channel]?.hasCredentials == true ? "重新登录" : "登录") + channel.title,
                                                systemImage: "arrow.right.circle"
                                            )
                                        }
                                    }
                                }
                                .id(item)
                            }
                        }
                        .padding(.horizontal, ParcelAppearance.screenPadding)
                        .padding(.vertical, 8)
                    }
                    .onChange(of: selectedChannel) { value in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo(value, anchor: .center)
                        }
                    }
                }
            }

            Divider()
                .overlay(ParcelAppearance.divider)
        }
        .background(.bar)
    }

    // MARK: - Overview Glance Bar & Sync Status Strip

    private func overviewGlanceBar(_ view: ListSnapshot) -> some View {
        HStack(spacing: 10) {
            glanceTile(
                title: "待取件",
                count: view.arrived.count,
                symbol: "archivebox.fill",
                tint: ParcelAppearance.statusReady,
                active: category == .arrived
            ) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    category = category == .arrived ? .active : .arrived
                }
                UISelectionFeedbackGenerator().selectionChanged()
            }

            glanceTile(
                title: view.delivering.isEmpty ? "运输中" : "派送/运输",
                count: view.transitCount,
                symbol: view.delivering.isEmpty ? "shippingbox.fill" : "paperplane.fill",
                tint: ParcelAppearance.statusTransit,
                active: category == .transit
            ) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    category = category == .transit ? .active : .transit
                }
                UISelectionFeedbackGenerator().selectionChanged()
            }

            glanceTile(
                title: "已签收",
                count: view.signed.count,
                symbol: "checkmark.circle.fill",
                tint: .secondary,
                active: category == .signed
            ) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    category = category == .signed ? .active : .signed
                }
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }

    private func glanceTile(
        title: String,
        count: Int,
        symbol: String,
        tint: Color,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(count > 0 || active ? tint : Color.secondary)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                Text("\(count)")
                    .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                    .foregroundStyle(count > 0 ? (tint == .secondary ? Color.primary : tint) : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .parcelCard(
                radius: 14,
                border: active ? (tint == .secondary ? ParcelAppearance.brandBorder : tint.opacity(0.45)) : ParcelAppearance.cardBorder
            )
        }
        .buttonStyle(ParcelPressButtonStyle(scale: 0.97))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel("\(title) \(count) 件")
    }

    private var syncStatusBar: some View {
        HStack(spacing: 8) {
            if store.isLoading {
                ProgressView()
                    .scaleEffect(0.75)
                Text("正在同步快递…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let last = store.lastUpdated {
                Image(systemName: "clock")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text("更新于 " + last.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("下拉或点右侧刷新")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if !store.expiredChannels.isEmpty {
                Button {
                    showLogin = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                        Text("\(store.expiredChannels.count) 个过期")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(ParcelAppearance.statusAmber)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(ParcelAppearance.statusAmberSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(ParcelAppearance.statusAmberBorder, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }

            Button {
                requestListRefresh()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                    Text("刷新")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(store.isLoading ? Color.secondary : ParcelAppearance.brand)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(ParcelAppearance.brandSoft, in: Capsule())
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(ParcelPressButtonStyle(scale: 0.96))
            .disabled(store.isLoading)
            .accessibilityLabel("刷新全部包裹")
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Banners

    private func syncErrorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(ParcelAppearance.statusAmber)
                    .accessibilityHidden(true)
                Text("同步提示")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    store.errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }

            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("重试同步") {
                    Task { await store.refresh() }
                }
                .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.statusAmber))
                .disabled(store.isLoading)

                if store.needsLogin {
                    Button("账号管理") { showLogin = true }
                        .buttonStyle(ParcelTonalButtonStyle(tint: ParcelAppearance.brand))
                }
            }
        }
        .padding(14)
        .parcelCard(
            radius: 14,
            border: ParcelAppearance.statusAmberBorder,
            fill: ParcelAppearance.statusAmberSurface
        )
    }

    private func activeFilterBar(matchCount: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.subheadline)
                .foregroundStyle(ParcelAppearance.brand)
                .accessibilityHidden(true)
            Text("已筛选 \(parcelFilter.count) 项 · 共 \(matchCount) 件")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("调整") { showFilters = true }
                .font(.caption.weight(.semibold))
                .foregroundStyle(ParcelAppearance.brand)
                .frame(minHeight: 32)
            Button("清除") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    parcelFilter = ParcelFilter()
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(minHeight: 32)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .parcelCard(radius: 12, border: ParcelAppearance.brandBorder, fill: ParcelAppearance.brandSoft)
    }

    // MARK: - Feed Content

    @ViewBuilder
    private func feedContent(_ view: ListSnapshot) -> some View {
        switch category {
        case .manual:
            manualFeedSection
        case .active:
            if view.activeCount == 0 {
                if selectedChannel == .all && search.isEmpty && parcelFilter.isEmpty && view.totalCount > 0 {
                    ParcelEmptyCard(
                        symbol: "checkmark.circle",
                        title: "暂无进行中的包裹",
                        message: "当前没有待取件、派送中或运输中的包裹，历史与寄件共 \(view.totalCount) 件。",
                        tint: ParcelAppearance.brand,
                        actionTitle: "查看全部 \(view.totalCount) 件",
                        actionSymbol: "list.bullet"
                    ) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            category = .all
                        }
                    }
                } else {
                    emptyStateForScope(view)
                }
            } else {
                parcelSection("待取件", view.arrived, stationGroups: view.arrivedStationGroups, accent: ParcelAppearance.statusReady, symbol: "archivebox.fill", showStationToggle: true)
                parcelSection("派送中", view.delivering, accent: ParcelAppearance.statusTransit, symbol: "paperplane.fill")
                parcelSection("运输中", view.inTransit, accent: ParcelAppearance.statusTransit, symbol: "shippingbox.fill")
            }
        case .all:
            if view.scoped.isEmpty {
                emptyStateForScope(view)
            } else {
                parcelSection("待取件", view.arrived, stationGroups: view.arrivedStationGroups, accent: ParcelAppearance.statusReady, symbol: "archivebox.fill", showStationToggle: true)
                parcelSection("派送中", view.delivering, accent: ParcelAppearance.statusTransit, symbol: "paperplane.fill")
                parcelSection("运输中", view.inTransit, accent: ParcelAppearance.statusTransit, symbol: "shippingbox.fill")
                parcelSection("已签收", view.signed, accent: .secondary, symbol: "checkmark.circle.fill", showCompactToggle: true)
                parcelSection("我寄出的", view.sentParcels, accent: ParcelAppearance.statusAmber, symbol: "paperplane.fill")
            }
        case .arrived:
            if view.arrived.isEmpty {
                emptyStateForScope(view)
            } else {
                parcelSection("待取件", view.arrived, stationGroups: view.arrivedStationGroups, accent: ParcelAppearance.statusReady, symbol: "archivebox.fill", showStationToggle: true)
            }
        case .transit:
            if view.transitCount == 0 {
                emptyStateForScope(view)
            } else {
                parcelSection("派送中", view.delivering, accent: ParcelAppearance.statusTransit, symbol: "paperplane.fill")
                parcelSection("运输中", view.inTransit, accent: ParcelAppearance.statusTransit, symbol: "shippingbox.fill")
            }
        case .signed:
            if view.signed.isEmpty {
                emptyStateForScope(view)
            } else {
                parcelSection("已签收", view.signed, accent: .secondary, symbol: "checkmark.circle.fill", showCompactToggle: true)
            }
            if !hiddenSet.isEmpty {
                restoreArchivedButton
            }
        case .friend:
            if view.friend.isEmpty {
                emptyStateForScope(view)
            } else {
                parcelSection("亲友件", view.friend, accent: ParcelAppearance.statusFriend, symbol: "person.2.fill")
            }
        case .sent:
            if view.sentParcels.isEmpty {
                if selectedChannel != .all {
                    emptyStateForScope(view)
                } else {
                    ParcelEmptyCard(
                        symbol: "paperplane.fill",
                        title: "暂无寄件记录",
                        message: "登录中通或圆通账号后，你寄出的包裹会自动汇总在这里。",
                        tint: ParcelAppearance.statusAmber,
                        actionTitle: "管理账号",
                        actionSymbol: "person.crop.circle"
                    ) {
                        showLogin = true
                    }
                }
            } else {
                parcelSection("我寄出的", view.sentParcels, accent: ParcelAppearance.statusAmber, symbol: "paperplane.fill")
            }
            if !hiddenSet.isEmpty {
                restoreArchivedButton
            }
        }
    }

    @ViewBuilder
    private func emptyStateForScope(_ view: ListSnapshot) -> some View {
        if store.isLoading {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在加载包裹数据…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .parcelCard()
        } else if let channel = selectedChannel.channel,
                  let state = store.accountStates[channel],
                  view.channelTotalCount(selectedChannel) == 0,
                  search.isEmpty && parcelFilter.isEmpty {
            switch state {
            case .notLoggedIn:
                ParcelEmptyCard(
                    symbol: ParcelAppearance.channelSymbol(channel),
                    title: "尚未登录\(channel.title)",
                    message: "连接\(channel.title)账号后，相关包裹和物流将自动同步。",
                    tint: ParcelAppearance.channelColor(channel),
                    actionTitle: "登录\(channel.title)",
                    actionSymbol: "arrow.right.circle"
                ) {
                    loginChannel = channel
                }
            case .expired:
                ParcelEmptyCard(
                    symbol: "exclamationmark.circle.fill",
                    title: "\(channel.title)登录已过期",
                    message: "同步已暂停，重新登录后即可恢复最新包裹动态。",
                    tint: ParcelAppearance.statusAmber,
                    actionTitle: "重新登录\(channel.title)",
                    actionSymbol: "arrow.clockwise"
                ) {
                    loginChannel = channel
                }
            case .saved:
                ParcelEmptyCard(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "\(channel.title)凭据待验证",
                    message: "下拉刷新或点击下方按钮同步，验证账号登录状态。",
                    tint: ParcelAppearance.brand,
                    actionTitle: "立即同步",
                    actionSymbol: "arrow.clockwise"
                ) {
                    Task { await store.refresh(channel: channel) }
                }
            case .failed:
                ParcelEmptyCard(
                    symbol: "exclamationmark.triangle.fill",
                    title: "\(channel.title)同步失败",
                    message: "请检查网络状态后重试，本地已缓存数据不受影响。",
                    tint: ParcelAppearance.statusAmber,
                    actionTitle: "重新同步",
                    actionSymbol: "arrow.clockwise"
                ) {
                    Task { await store.refresh(channel: channel) }
                }
            case .verified:
                ParcelEmptyCard(
                    symbol: "shippingbox",
                    title: "\(channel.title)暂无包裹",
                    message: "当前没有可显示的包裹记录，可下拉刷新获取最新状态。",
                    tint: ParcelAppearance.brand
                )
            }
        } else if selectedChannel != .all && category != .all && view.channelTotalCount(selectedChannel) > 0 {
            let total = view.channelTotalCount(selectedChannel)
            ParcelEmptyCard(
                symbol: "shippingbox",
                title: "\(selectedChannel.rawValue)暂无「\(category.rawValue)」包裹",
                message: "该渠道在其他状态下共有 \(total) 件包裹。",
                tint: ParcelAppearance.brand,
                actionTitle: "查看\(selectedChannel.rawValue)全部 \(total) 件",
                actionSymbol: "list.bullet"
            ) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    category = .all
                }
            }
        } else if !search.isEmpty || !parcelFilter.isEmpty {
            if category != .all && view.totalCount > 0 {
                ParcelEmptyCard(
                    symbol: "magnifyingglass",
                    title: "「\(category.rawValue)」中无匹配包裹",
                    message: "在「全部」分类中找到 \(view.totalCount) 件匹配包裹。",
                    tint: ParcelAppearance.brand,
                    actionTitle: "查看全部 \(view.totalCount) 件",
                    actionSymbol: "list.bullet"
                ) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        category = .all
                    }
                }
            } else {
                ParcelEmptyCard(
                    symbol: "magnifyingglass",
                    title: "没有匹配的包裹",
                    message: "试试更换关键词，或清除当前的筛选条件。",
                    tint: ParcelAppearance.brand,
                    actionTitle: parcelFilter.isEmpty ? nil : "清除筛选",
                    actionSymbol: parcelFilter.isEmpty ? nil : "xmark.circle"
                ) {
                    parcelFilter = ParcelFilter()
                    search = ""
                }
            }
        } else {
            ParcelEmptyCard(
                symbol: "shippingbox",
                title: "暂无\(category == .all ? "" : category.rawValue)包裹",
                message: "下拉刷新同步最新物流动态。",
                tint: ParcelAppearance.brand
            )
        }
    }

    private var restoreArchivedButton: some View {
        Button {
            clearArchived()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.subheadline.weight(.semibold))
                Text("恢复已归档的 \(hiddenSet.count) 件签收包裹")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(ParcelAppearance.brand)
            .frame(maxWidth: .infinity, minHeight: 48)
            .parcelCard(radius: 14, border: ParcelAppearance.brandBorder)
        }
        .buttonStyle(ParcelPressButtonStyle())
    }

    // MARK: - Parcel Section & Card Rows

    @ViewBuilder
    private func parcelSection(
        _ title: String,
        _ items: [ParcelItem],
        stationGroups: [StationParcelGroup] = [],
        accent: Color,
        symbol: String,
        showStationToggle: Bool = false,
        showCompactToggle: Bool = false
    ) -> some View {
        if !items.isEmpty {
            // 直接使用 Section 挂入外层 LazyVStack（不包裹普通 VStack），保证数百张包裹卡片真正按需懒加载。
            Section {
                if title == "待取件" && groupPickupByStation {
                    ForEach(stationGroups) { group in
                        Section {
                            parcelCards(group.parcels)
                        } header: {
                            HStack(spacing: 6) {
                                Image(systemName: "mappin.and.ellipse")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ParcelAppearance.statusReady)
                                    .accessibilityHidden(true)
                                Text(group.id)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(group.parcels.count) 件")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 6)
                            .padding(.top, 4)
                        }
                    }
                } else {
                    parcelCards(items)
                }
            } header: {
                HStack(spacing: 6) {
                    ParcelSectionHeader(title: title, count: items.count, symbol: symbol, accent: accent)
                    if showStationToggle && items.count > 1 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                groupPickupByStation.toggle()
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: groupPickupByStation ? "mappin.and.ellipse" : "list.bullet")
                                    .font(.caption2.weight(.semibold))
                                Text(groupPickupByStation ? "按驿站" : "按时间")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(groupPickupByStation ? ParcelAppearance.statusReady : Color.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                groupPickupByStation ? ParcelAppearance.statusReadySurface : ParcelAppearance.muted,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(groupPickupByStation ? "当前按驿站分组，点击按时间排序" : "当前按时间排序，点击按驿站分组")
                    }
                    if showCompactToggle && items.count > 1 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                compactParcelRows.toggle()
                            }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Text(compactParcelRows ? "标准视图" : "紧凑视图")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(ParcelAppearance.muted, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private func parcelCards(_ items: [ParcelItem]) -> some View {
        ForEach(items) { pkg in
            let isReadyHighlight = pkg.isArrived && !pkg.isSigned
            let cardBorder = isReadyHighlight ? ParcelAppearance.statusReadyBorder : ParcelAppearance.cardBorder
            if selecting {
                selectionCard(pkg.mailNo, border: cardBorder) {
                    ParcelSummaryRow(
                        parcel: pkg,
                        note: note(for: pkg),
                        compact: compactParcelRows,
                        showChevron: false,
                        allowQuickCopy: false
                    )
                }
            } else {
                ParcelSummaryRow(
                    parcel: pkg,
                    note: note(for: pkg),
                    compact: compactParcelRows,
                    showChevron: true,
                    allowQuickCopy: true,
                    onOpen: { navPath.append(pkg) },
                    onCopied: { showToast($0) }
                )
                .padding(.horizontal, 14)
                .padding(.vertical, compactParcelRows && pkg.isSigned ? 10 : 13)
                .parcelCard(radius: ParcelAppearance.cardRadius, border: cardBorder, elevated: false)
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

    // MARK: - Manual Parcels Section

    @ViewBuilder
    private var manualFeedSection: some View {
        if manualParcels.isEmpty {
            ParcelEmptyCard(
                symbol: "doc.text.magnifyingglass",
                title: "还没有手动查询记录",
                message: "输入运单号查询物流，成功查到的包裹会自动保存在这里方便追踪。",
                tint: ParcelAppearance.brand,
                actionTitle: "查询快递单号",
                actionSymbol: "magnifyingglass"
            ) {
                navPath.append(Route.query(""))
            }
        } else {
            Section {
                ForEach(manualParcels) { item in
                    if selecting {
                        selectionCard(item.mailNo, border: ParcelAppearance.cardBorder) {
                            manualRowContent(item)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                navPath.append(Route.query(item.mailNo))
                            } label: {
                                manualRowContent(item)
                            }
                            .buttonStyle(ParcelListRowButtonStyle())

                            Menu {
                                Button {
                                    UIPasteboard.general.string = item.mailNo
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    showToast("已复制运单号")
                                } label: { Label("复制运单号", systemImage: "doc.on.doc") }
                                Button {
                                    selecting = true
                                    selection.add([item.mailNo])
                                } label: { Label("多选运单号", systemImage: "checkmark.circle") }
                                Button(role: .destructive) {
                                    ManualStore.remove(mailNo: item.mailNo)
                                    reloadManual()
                                } label: { Label("删除记录", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("更多操作")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .parcelCard(elevated: false)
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
                            Button(role: .destructive) {
                                ManualStore.remove(mailNo: item.mailNo)
                                reloadManual()
                            } label: {
                                Label("删除记录", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    ParcelSectionHeader(title: "手动查询", count: manualParcels.count, symbol: "doc.text.magnifyingglass", accent: ParcelAppearance.brand)
                    Button {
                        requestListRefresh()
                    } label: {
                        HStack(spacing: 5) {
                            if refreshingManual {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                            }
                            Text(refreshingManual ? "刷新中" : "全部刷新")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(ParcelAppearance.brand)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(ParcelAppearance.brandSoft, in: Capsule())
                        .frame(minHeight: 34)
                    }
                    .buttonStyle(ParcelPressButtonStyle(scale: 0.96))
                    .disabled(refreshingManual)
                }
                .padding(.top, 2)
            }
        }
    }

    private func manualRowContent(_ item: ManualParcel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.mailNo)
                    .font(.subheadline.weight(.semibold).monospaced())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if !item.status.isEmpty {
                    ParcelBadge(title: item.status, color: ParcelAppearance.brand)
                }
            }
            HStack(spacing: 6) {
                if !item.company.isEmpty {
                    Text(item.company)
                }
                Text(item.updatedAt, style: .relative)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !item.latest.isEmpty {
                Text(item.latest)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ParcelAppearance.subtleInset, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: - Selection Bar & Selection Card

    private var selectionBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(ParcelAppearance.divider)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已选 \(selection.count) 个")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Button("清空选择") { selection.clear() }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(selection.count == 0 ? Color.secondary : ParcelAppearance.brand)
                        .disabled(selection.count == 0)
                }
                Spacer(minLength: 4)
                Menu {
                    Button {
                        copyPickupCodes()
                    } label: { Label("复制取件码（\(selectedCodes.count)）", systemImage: "qrcode") }
                        .disabled(selectedCodes.isEmpty)
                    Button(role: .destructive) { showArchiveConfirmation = true } label: {
                        Label("归档已签收（\(archivableSelection.count)）", systemImage: "archivebox")
                    }
                    .disabled(archivableSelection.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title2)
                        .foregroundStyle(ParcelAppearance.brand)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多批量操作")

                Button {
                    copySelection()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                        Text("复制运单号")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(
                        ParcelAppearance.brandButton.opacity(selection.count == 0 ? 0.38 : 1.0),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(ParcelPressButtonStyle(scale: 0.97))
                .disabled(selection.count == 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private func selectionCard<Content: View>(_ mailNo: String, border: Color, @ViewBuilder content: () -> Content) -> some View {
        let checked = selection.contains(mailNo)
        let selectable = TrackingNumberSelection.isSelectable(mailNo)
        return Button {
            selection.toggle(mailNo)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(checked ? ParcelAppearance.brand : Color.secondary.opacity(0.6))
                    .accessibilityHidden(true)
                content()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .parcelCard(
                radius: ParcelAppearance.cardRadius,
                border: checked ? ParcelAppearance.brand : border,
                elevated: false
            )
            .opacity(selectable ? 1.0 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(ParcelListRowButtonStyle())
        .disabled(!selectable)
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityHint(checked ? "取消选择运单号" : "选择运单号")
    }

    // MARK: - Actions & Helpers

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

    private func toggleVisibleSelection(_ numbers: [String], allSelected: Bool) {
        if allSelected {
            selection.remove(numbers)
        } else {
            selection.add(numbers)
        }
    }

    private func endSelection() {
        selection.clear()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            selecting = false
        }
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
        showToast("已归档隐藏，可在签收分类恢复")
    }

    private func archiveSelection() {
        let numbers = archivableSelection
        guard !numbers.isEmpty, !store.accountScope.isEmpty else { return }
        hiddenSet.formUnion(numbers)
        ParcelArchives.save(hiddenSet, scope: store.accountScope)
        endSelection()
        showToast("已归档 \(numbers.count) 件已签收包裹")
    }

    private func clearArchived() {
        hiddenSet.removeAll()
        ParcelArchives.save(hiddenSet, scope: store.accountScope)
        showToast("已恢复全部归档包裹")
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

    private func reauthenticated(_ channel: PackageStore.Channel) {
        Task { await store.accountDidChange(channel) }
    }

    private func isExpired(_ tab: ChannelTab) -> Bool {
        guard let channel = tab.channel else { return false }
        return store.accountStates[channel] == .expired
    }

    @MainActor
    private func refreshManual(_ items: [ManualParcel]) async {
        guard !refreshingManual, !items.isEmpty else { return }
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
}

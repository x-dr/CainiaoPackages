import SwiftUI
import UIKit

struct PackageListView: View {
    @StateObject private var store = PackageStore()
    @State private var showLogin = false
    @State private var search = ""
    @State private var parcelFilter = ParcelFilter()
    @State private var showFilters = false
    @State private var tab: Tab = .all
    @State private var manualVersion = 0
    @AppStorage("hiddenSigned") private var hiddenRaw = ""
    @State private var refreshingManual = false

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
            [$0.mailNo, $0.title, $0.company, $0.pickupCode, $0.station, $0.receiverDisplay, $0.sourceDesc, $0.route, $0.shopName ?? "", $0.senderName ?? "", $0.carrierSource ?? ""]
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
        case .manual: return ManualStore.load().count
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.needsLogin && (tab.accountSource == nil || tab == .taobao) {
                    Section {
                        Button("登录淘宝账号（菜鸟）") { showLogin = true }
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
            .navigationTitle("我的包裹")
            .safeAreaInset(edge: .top) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Tab.allCases) { t in
                                Button {
                                    tab = t
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(t.rawValue)
                                        Text("\(count(t))").monospacedDigit()
                                    }
                                    .font(.subheadline.weight(tab == t ? .semibold : .regular))
                                    .foregroundStyle(tab == t ? Color.white : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .fixedSize()
                                    .background(tab == t ? Color.accentColor : Color.secondary.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(tab == t ? .isSelected : [])
                                .id(t)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                    }
                    .onChange(of: tab) { value in
                        withAnimation { proxy.scrollTo(value, anchor: .center) }
                    }
                }
                .background(.bar)
            }
            .searchable(text: $search, prompt: "运单号 / 商品 / 店铺 / 收件人")
            .refreshable { await store.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("账号") { showLogin = true }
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
                    NavigationLink {
                        QueryView()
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
            .overlay {
                if tab != .manual && tab.accountSource == nil && count(tab) == 0 && !store.isLoading {
                    VStack(spacing: 8) {
                        Image(systemName: "shippingbox")
                            .font(.largeTitle).foregroundStyle(.secondary)
                        Text(store.needsLogin ? "尚未登录" : (search.isEmpty && parcelFilter.isEmpty ? "暂无包裹" : "没有匹配结果"))
                            .font(.headline)
                        Text(store.errorMessage ?? (parcelFilter.isEmpty ? "下拉刷新试试" : "调整筛选条件或清除筛选"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding()
                    .allowsHitTesting(false)
                }
            }
            .alert("提示", isPresented: Binding(
                get: { store.errorMessage != nil && !store.packages.isEmpty },
                set: { if !$0 { store.errorMessage = nil } })) {
                Button("好", role: .cancel) {}
                if store.needsLogin {
                    Button("去登录") { showLogin = true }
                }
            } message: {
                Text(store.errorMessage ?? "")
            }
            .sheet(isPresented: $showFilters) {
                ParcelFilterView(parcels: searchResults.filter { tab.accountSource?.matches($0) ?? true }, draft: parcelFilter) { selection in
                    parcelFilter = selection
                    if tab.accountSource == nil { tab = .all }
                }
            }
            .sheet(isPresented: $showLogin) {
                AccountsView { Task { await store.refresh() } }
            }
            .task { await store.refresh() }
        }
    }

    private func accountParcels(_ account: ParcelAccountSource) -> [ParcelItem] {
        filtered.filter { account.matches($0) }
    }

    @ViewBuilder
    private func accountSection(_ account: ParcelAccountSource) -> some View {
        let items = accountParcels(account)
        let received = items.filter { $0.isSentParcel != true }
        let sent = items.filter { $0.isSentParcel == true }
        if items.isEmpty && !store.isLoading {
            Section {
                Text("暂无匹配包裹")
                    .foregroundStyle(.secondary)
                Button {
                    showLogin = true
                } label: {
                    Label("管理登录账号", systemImage: "person.crop.circle")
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
                    NavigationLink {
                        QueryView(initialMailNo: item.mailNo)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.mailNo).font(.headline).monospaced()
                                Spacer()
                                if !item.status.isEmpty {
                                    Text(item.status).font(.subheadline.bold())
                                        .foregroundStyle(.blue)
                                }
                            }
                            HStack(spacing: 6) {
                                if !item.company.isEmpty { Text(item.company) }
                                Text(item.updatedAt, style: .relative)
                            }
                            .font(.caption).foregroundStyle(.secondary)
                            if !item.latest.isEmpty {
                                Text(item.latest).font(.caption)
                                    .foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .contextMenu {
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

    private func refreshManual(_ items: [ManualParcel]) async {
        refreshingManual = true
        defer { refreshingManual = false; manualVersion += 1 }
        for item in items {
            if let r = try? await MtopClient.shared.traceDetailed(mailNo: item.mailNo),
               !r.nodes.isEmpty {
                ManualStore.upsert(ManualParcel(
                    mailNo: item.mailNo, company: r.company, status: r.status,
                    latest: r.nodes.first?.text ?? "", updatedAt: Date()))
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ParcelItem]) -> some View {
        if !items.isEmpty {
            Section("\(title)（\(items.count)）") {
                ForEach(items) { pkg in
                    NavigationLink(value: pkg) { ParcelSummaryRow(parcel: pkg) }
                        .contextMenu {
                            ParcelCopyMenu(parcel: pkg)
                            if pkg.isSigned {
                                Button {
                                    hiddenRaw = (Array(hiddenSet) + [pkg.mailNo]).joined(separator: ",")
                                } label: { Label("归档隐藏", systemImage: "archivebox") }
                            }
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
                if !parcel.title.isEmpty {
                    Text(parcel.title).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .contextMenu { ParcelCopyButton(title: "复制商品名称", value: parcel.title) }
                }
                CopyableParcelField("运单号", value: parcel.mailNo, monospaced: true)
                CopyableParcelField("店铺", value: parcel.shopName ?? "")
                CopyableParcelField("寄件方", value: parcel.senderName ?? "")
                CopyableParcelField("快递员姓名", value: parcel.courierName ?? "")
                CopyableParcelField("订单创建时间", value: parcel.orderCreatedAt ?? "")
                if !parcel.company.isEmpty { CopyableParcelField("快递公司", value: parcel.company) }
                if !parcel.statusText.isEmpty { CopyableParcelField("状态", value: parcel.statusText) }
                if !parcel.isSigned, !displayPickupCode.isEmpty {
                    LabeledContent("取件码") {
                        Text(displayPickupCode).font(.title2.bold().monospaced())
                            .foregroundStyle(.green)
                    }
                    .contextMenu { ParcelCopyButton(title: "复制取件码", value: displayPickupCode) }
                } else if !parcel.isSigned, parcel.codeHidden {
                    LabeledContent("取件码", value: "接口不下发，见短信/菜鸟 App")
                }
                if !displayStation.isEmpty { CopyableParcelField("驿站", value: displayStation) }
                if parcel.isFriend { LabeledContent("类型", value: "亲友件") }
                if !parcel.receiver.isEmpty { CopyableParcelField("收件人", value: parcel.receiver) }
                if let remark = parcel.bindingRemark { CopyableParcelField("绑定备注", value: remark) }
                if let phone = parcel.receiverPhone { CopyableParcelField("收件号码", value: phone) }
                if let address = parcel.stationAddress { CopyableParcelField("驿站地址", value: address) }
                else if !extraStationAddress.isEmpty { CopyableParcelField("驿站地址", value: extraStationAddress) }
                if let source = parcel.carrierSource, !source.isEmpty {
                    CopyableParcelField("数据来源", value: source)
                }
                if parcel.isSentParcel == true { LabeledContent("类型", value: "我寄出的") }
                if !parcel.sourceDesc.isEmpty { CopyableParcelField("来源", value: parcel.sourceDesc) }
                if !parcel.route.isEmpty { CopyableParcelField("线路", value: parcel.route) }
                if parcel.goodsNum > 0 { LabeledContent("件数", value: "\(parcel.goodsNum)") }
                if !parcel.consignDate.isEmpty { CopyableParcelField("揽收", value: parcel.consignDate) }
                if !parcel.eta.isEmpty, !parcel.isSigned { CopyableParcelField("送达相关时间", value: parcel.eta) }
                if !parcel.signedDate.isEmpty { CopyableParcelField("签收时间", value: parcel.signedDate) }
                if !parcel.officeTime.isEmpty { CopyableParcelField("驿站营业", value: parcel.officeTime) }
                if !parcel.postmanMobile.isEmpty,
                   let url = URL(string: "tel:\(parcel.postmanMobile)") {
                    LabeledContent("快递员") {
                        Link(parcel.postmanMobile, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制快递员电话", value: parcel.postmanMobile) }
                    }
                }
                if !parcel.detailAddress.isEmpty {
                    CopyableParcelField("详细地址", value: parcel.detailAddress)
                }
                if !parcel.coordinate.isEmpty,
                   let url = URL(string: "https://maps.apple.com/?q=\(parcel.coordinate)") {
                    LabeledContent("订单关联坐标") {
                        Link(parcel.coordinate, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制订单关联坐标", value: parcel.coordinate) }
                    }
                }
                if let coordinate = parcel.stationCoordinate,
                   let url = URL(string: "https://maps.apple.com/?q=\(coordinate)") {
                    LabeledContent("驿站坐标") { Link(coordinate, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制驿站坐标", value: coordinate) } }
                }
                if !parcel.stationPhone.isEmpty,
                   let url = URL(string: "tel:\(parcel.stationPhone)") {
                    LabeledContent("驿站电话") {
                        Link(parcel.stationPhone, destination: url)
                            .contextMenu { ParcelCopyButton(title: "复制驿站电话", value: parcel.stationPhone) }
                    }
                }
            }
            Section("物流轨迹") {
                if loading {
                    HStack { ProgressView(); Text("加载中…") }
                } else if let error {
                    Text(error).foregroundStyle(.red)
                } else if nodes.isEmpty {
                    Text("暂无轨迹").foregroundStyle(.secondary)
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
        .navigationTitle("包裹详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadTrace()
            loading = false
        }
    }

    private func loadTrace() async {
        let source = parcel.carrierSource ?? ""
        // 中通详情能补取件码/驿站，优先；失败再退菜鸟轨迹。
        if source.contains("中通") {
            do {
                let detail = try await ZTOClient.shared.detail(mailNo: parcel.mailNo)
                extraPickupCode = detail.pickupCode
                extraStation = detail.station
                extraStationAddress = detail.stationAddress
                if !detail.nodes.isEmpty {
                    nodes = detail.nodes
                    return
                }
            } catch {
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
            if let trace = try? await ZTOClient.shared.trace(mailNo: parcel.mailNo),
               !trace.isEmpty {
                nodes = trace
                error = nil
                return
            }
        }
        if source.contains("圆通") {
            do {
                let trace = try await YTOClient.shared.trace(mailNo: parcel.mailNo)
                if !trace.isEmpty {
                    nodes = trace
                    return
                }
            } catch {
                self.error = (error as? CarrierError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
        do {
            if usesJD {
                nodes = try await JDClient.shared.trace(mailNo: parcel.mailNo)
            } else {
                nodes = try await MtopClient.shared.trace(mailNo: parcel.mailNo)
            }
            if !nodes.isEmpty { error = nil }
        } catch {
            if nodes.isEmpty {
                self.error = (error as? MtopError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

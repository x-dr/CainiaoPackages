import Foundation
import UserNotifications

@MainActor
final class PackageStore: ObservableObject {
    @Published var packages: [ParcelItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var needsLogin = false
    @Published var lastUpdated: Date?

    // 前台可以接收正在运行的后台同步结果，两个入口不能同时写缓存。
    private static var foregroundSyncInProgress = false
    private static var backgroundSync: Task<FetchResult, Error>?

    private static var legacyCacheDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: cacheURL.path))?[.modificationDate] as? Date
    }
    private static var cacheDate: Date? { snapshot().updatedAt }
    static var cacheURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("packages-cache.json")
    }
    static func loadCache() -> [ParcelItem] { merge(snapshot().channels) }

    enum Channel: String, CaseIterable, Codable, Identifiable {
        var id: String { rawValue }
        case cainiao, jd, pdd, sf, fc, zto, yto, mi, hw
        var title: String {
            switch self {
            case .cainiao: return "菜鸟"
            case .jd: return "京东"
            case .pdd: return "拼多多"
            case .sf: return "顺丰"
            case .fc: return "丰巢"
            case .zto: return "中通"
            case .yto: return "圆通"
            case .mi: return "小米"
            case .hw: return "华为"
            }
        }
    }

    @Published private(set) var accountStates: [Channel: AccountSyncState] = [:]
    @Published private(set) var lastSyncDates: [Channel: Date] = [:]
    @Published private(set) var accountStatusLoaded = false
    @Published private(set) var accountScope = ""
    private static var generation = 0

    private func updateSyncDates(from snap: Snapshot) {
        var dates: [Channel: Date] = [:]
        for channel in Channel.allCases {
            if let date = snap.channels[channel.rawValue]?.updatedAt {
                dates[channel] = date
            }
        }
        lastSyncDates = dates
    }

    func reloadAccountStates() async {
        do {
            let keys = try await Self.identities()
            accountStates = Dictionary(uniqueKeysWithValues: Channel.allCases.map { channel in
                (channel, SessionLedger.state(channel.rawValue, identity: keys[channel]))
            })
            accountScope = keys.isEmpty ? "" : TokenStore.digest(keys.sorted { $0.key.rawValue < $1.key.rawValue }.map { $0.key.rawValue + ":" + $0.value }.joined(separator: "|"))
            accountStatusLoaded = true
            needsLogin = keys.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var hasAccount: Bool { accountStates.values.contains { $0.hasCredentials } }
    var expiredChannels: [Channel] { Channel.allCases.filter { accountStates[$0] == .expired } }

    func accountDidChange(_ channel: Channel) async {
        Self.generation += 1
        SessionLedger.reset(channel.rawValue)
        do {
            let keys = try await Self.identities()
            let snap = try Self.reconcile(keys)
            packages = Self.merge(snap.channels)
            lastUpdated = snap.updatedAt
            updateSyncDates(from: snap)
        } catch {
            packages = []
            lastSyncDates = [:]
            errorMessage = error.localizedDescription
        }
        await reloadAccountStates()
        while Self.foregroundSyncInProgress || Self.backgroundSync != nil {
            do { try await Task.sleep(nanoseconds: 150_000_000) }
            catch { return }
        }
        await refresh()
    }

    private static var channelCacheURL: URL {
        cacheURL.deletingLastPathComponent().appendingPathComponent("packages-channels-v1.json")
    }
    private static var snapshotURL: URL {
        cacheURL.deletingLastPathComponent().appendingPathComponent("packages-snapshot-v2.json")
    }
    private struct Snapshot: Codable {
        var channels: [String: ChannelSnapshot]
        var updatedAt: Date?
    }
    private static func snapshot() -> Snapshot {
        if let data = try? Data(contentsOf: snapshotURL),
           let value = try? JSONDecoder().decode(Snapshot.self, from: data) { return value }
        // Old channel dictionary has enum keys encoded as alternating key/value array.
        // Only identity-bound legacy channels may be migrated.
        if let data = try? Data(contentsOf: channelCacheURL),
           let old = try? JSONDecoder().decode([Channel: ChannelSnapshot].self, from: data) {
            return Snapshot(channels: Dictionary(uniqueKeysWithValues: old.map { ($0.key.rawValue, $0.value) }),
                            updatedAt: legacyCacheDate)
        }
        return Snapshot(channels: [:], updatedAt: nil)
    }
    private static func saveSnapshot(_ snapshot: Snapshot) throws {
        try JSONEncoder().encode(snapshot).write(
            to: snapshotURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Only remove legacy files after the new authoritative snapshot is durable.
        try? FileManager.default.removeItem(at: channelCacheURL)
        try? FileManager.default.removeItem(at: cacheURL)
    }
    private static func merge(_ channels: [String: ChannelSnapshot]) -> [ParcelItem] {
        let ca = channels[Channel.cainiao.rawValue]?.packages ?? []
        let otherOrder: [Channel] = [.sf, .jd, .pdd, .mi, .hw, .zto, .yto, .fc]
        let others = otherOrder.flatMap { channels[$0.rawValue]?.packages ?? [] }
        let received = ParcelMerger.merge(cainiao: ca.filter { $0.isSentParcel != true },
                                           carriers: others.filter { $0.isSentParcel != true })
        var sentSeen = Set<String>()
        let sent = (ca + others).filter { $0.isSentParcel == true && sentSeen.insert($0.mailNo.uppercased()).inserted }
        return received + sent
    }
    private static func reconcile(_ keys: [Channel: String]) throws -> Snapshot {
        let previous = snapshot()
        let identities = Dictionary(uniqueKeysWithValues: keys.map { ($0.key.rawValue, $0.value) })
        let matching = AccountCachePolicy.matching(previous.channels, identities: identities)
        if matching.count != previous.channels.count || !FileManager.default.fileExists(atPath: snapshotURL.path) {
            let reconciled = Snapshot(channels: matching, updatedAt: matching.isEmpty ? nil : previous.updatedAt)
            try saveSnapshot(reconciled)
            return reconciled
        }
        return previous
    }
    private static func identities() async throws -> [Channel: String] {
        var keys: [Channel: String] = [:]
        keys[.cainiao] = await MtopClient.shared.accountIdentity()
        keys[.jd] = try JDClient.accountIdentity()
        keys[.pdd] = try PDDClient.accountIdentity()
        keys[.sf] = try SFClient.accountIdentity()
        keys[.fc] = try FCClient.accountIdentity()
        let zto = try TokenStore.read(key: "ztoToken")
        if !zto.isEmpty { keys[.zto] = TokenStore.digest(zto) }
        keys[.yto] = try YTOClient.accountIdentity()
        keys[.mi] = try MiStoreClient.accountIdentity()
        keys[.hw] = try HWStoreClient.accountIdentity()
        return keys
    }

    private struct FetchResult {
        var snapshot: Snapshot
        var packages: [ParcelItem]
        var errors: [String] = []
    }

    private enum Outcome {
        case success([ParcelItem])
        case failed(String, needsLogin: Bool)
        case skipped
    }

    private static func fetch(_ channel: Channel, days: Int) async throws -> Outcome {
        do {
            try Task.checkCancellation()
            let items = try await withThrowingTaskGroup(of: [ParcelItem].self) { group in
                group.addTask {
                    switch channel {
                    case .cainiao: return try await MtopClient.shared.packages()
                    case .jd: return try await JDClient.shared.parcels()
                    case .pdd: return try await PDDClient.shared.parcels()
                    case .sf: return try await SFClient.shared.parcels()
                    case .fc: return try await FCClient.shared.parcels()
                    case .zto:
                        let result = try await ZTOClient.shared.parcels(days: days)
                        return result.receive + result.sent
                    case .yto:
                        let result = try await YTOClient.shared.parcels()
                        return result.receive + result.sent
                    case .mi: return try await MiStoreClient.shared.parcels()
                    case .hw: return try await HWStoreClient.shared.parcels()
                    }
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: 90_000_000_000)
                    throw MtopError.api("渠道同步超时")
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw MtopError.badResponse }
                return result
            }
            try Task.checkCancellation()
            return .success(items)
        } catch {
            try RequestCancellation.rethrowIfCancelled(error)
            var needsLogin = false
            if let e = error as? MtopError {
                if case .noLogin = e { needsLogin = true }
                if case .sessionExpired = e { needsLogin = true }
            }
            if let e = error as? CarrierError {
                switch e {
                case .notLoggedIn, .sessionExpired: needsLogin = true
                default: break
                }
            }
            return .failed(channel.title + "：" + error.localizedDescription, needsLogin: needsLogin)
        }
    }

    /// Independent channels overlap network waits; each channel retains ordered pagination.
    /// Never split an old merged record back into channels (metadata may belong to another account).
    private static func fetchMerged(only: Channel? = nil, forceFull: Bool = false,
                                    onProgress: ((FetchResult) -> Void)? = nil) async throws -> FetchResult {
        try Task.checkCancellation()
        let keys = try await identities()
        let startedGeneration = generation
        let initial = try reconcile(keys)
        guard !keys.isEmpty else { throw MtopError.noLogin }
        let eligible = Channel.allCases.filter { channel in
            (only == nil || channel == only) && SessionLedger.state(channel.rawValue, identity: keys[channel]).canSync
        }
        guard !eligible.isEmpty else { throw MtopError.sessionExpired }
        let windows = Dictionary(uniqueKeysWithValues: eligible.map { channel in
            (channel, channel == .zto ? SyncWindowPolicy.days(previous: initial.channels[channel.rawValue], now: Date(), forceFull: forceFull) : 180)
        })
        // 同步期间只有一个写入者，每个渠道落盘后复用同一份合并结果更新通知和列表。
        var result = FetchResult(snapshot: initial, packages: merge(initial.channels))
        var succeeded = 0
        try await withThrowingTaskGroup(of: (Channel, Outcome).self) { group in
            for channel in eligible {
                let days = windows[channel] ?? 180
                group.addTask { (channel, try await fetch(channel, days: days)) }
            }
            while let (channel, outcome) = try await group.next() {
                try Task.checkCancellation()
                let current = try await identities()
                try Task.checkCancellation()
                guard current == keys, generation == startedGeneration else {
                    group.cancelAll()
                    throw MtopError.api("账号已变更，请重新同步")
                }
                guard let identity = keys[channel] else { continue }
                switch outcome {
                case .success(let items):
                    let old = result.snapshot.channels[channel.rawValue]
                    let full = (windows[channel] ?? 180) == 180
                    let merged = SyncWindowPolicy.merging(previous: old?.packages ?? [], fresh: items, full: full)
                    let now = Date()
                    result.snapshot.channels[channel.rawValue] = ChannelSnapshot(identity: identity, packages: merged,
                        updatedAt: now, fullSyncAt: full ? now : old?.fullSyncAt)
                    result.snapshot.updatedAt = now
                    try saveSnapshot(result.snapshot)
                    SessionLedger.record(channel.rawValue, identity: identity, state: .verified)
                    let previous = result.packages
                    result.packages = merge(result.snapshot.channels)
                    if old != nil { notify(old: previous, new: result.packages) }
                    succeeded += 1
                case .failed(let message, let login):
                    SessionLedger.record(channel.rawValue, identity: identity, state: login ? .expired : .failed)
                    if !login { result.errors.append(message) }
                case .skipped: break
                }
                onProgress?(result)
            }
        }
        guard succeeded > 0 else {
            if result.errors.isEmpty { throw MtopError.sessionExpired }
            throw MtopError.api(result.errors.joined(separator: "\n"))
        }
        return result
    }

    /// 后台检查：拉最新列表，和缓存对比，新到站发通知。
    static func backgroundCheck() async -> Bool {
        guard !foregroundSyncInProgress, backgroundSync == nil, !Task.isCancelled else { return false }
        let task = Task { try await fetchMerged() }
        backgroundSync = task
        defer { backgroundSync = nil }
        do {
            _ = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            return true
        } catch {
            return false
        }
    }

    static func notify(old: [ParcelItem], new: [ParcelItem]) {
        let oldReceived = old.filter { $0.isSentParcel != true }
        let oldCodes = Dictionary(oldReceived.map { ($0.id.uppercased(), $0.pickupCode) },
                                  uniquingKeysWith: { first, second in
                                      second.isEmpty ? first : second
                                  })
        let oldArrived = Set(oldReceived.filter { $0.isArrived }.map { $0.id.uppercased() })
        for pkg in new where !pkg.isSigned && pkg.isSentParcel != true {
            let key = pkg.id.uppercased()
            guard !key.isEmpty else { continue }
            let newCode = !pkg.pickupCode.isEmpty && (oldCodes[key] ?? "") != pkg.pickupCode
            let newArrived = pkg.isArrived && !oldArrived.contains(key)
            guard newCode || newArrived else { continue }
            let content = UNMutableNotificationContent()
            content.title = "包裹到站"
            content.body = "\(pkg.company) \(pkg.title)"
                + (pkg.pickupCode.isEmpty ? " 取件码见短信" : " 取件码 \(pkg.pickupCode)")
                + (pkg.station.isEmpty ? "" : "（\(pkg.station)）")
            content.sound = .default
            let req = UNNotificationRequest(identifier: "arrive-\(key)",
                                            content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }

    func restoreSnapshot() async {
        do {
            let keys = try await Self.identities()
            let snap = try Self.reconcile(keys)
            packages = Self.merge(snap.channels)
            lastUpdated = snap.updatedAt
            updateSyncDates(from: snap)
            await reloadAccountStates()
        } catch { errorMessage = error.localizedDescription }
    }

    func lastSync(_ channel: Channel) -> Date? {
        lastSyncDates[channel]
    }

    init() {
        // Do not expose a previous account's cache before resolving current credentials.
    }

    func refresh(channel: Channel? = nil, full: Bool = false) async {
        // 在首次挂起前占用同步入口，避免启动、按钮和连续下拉重复读取缓存。
        guard !Self.foregroundSyncInProgress, !Task.isCancelled else { return }
        Self.foregroundSyncInProgress = true
        isLoading = true
        defer {
            isLoading = false
            Self.foregroundSyncInProgress = false
        }

        if let background = Self.backgroundSync {
            let result = await background.result
            guard !Task.isCancelled else { return }
            // 常规下拉复用后台结果。后台失败、被系统取消或指定同步范围时继续前台请求。
            if channel == nil, !full, case .success(let completed) = result {
                errorMessage = completed.errors.isEmpty ? nil : completed.errors.joined(separator: "\n")
                await restoreSnapshot()
                return
            }
        }

        do {
            let keys = try await Self.identities()
            let snap = try Self.reconcile(keys)
            packages = Self.merge(snap.channels)
            lastUpdated = snap.updatedAt
            updateSyncDates(from: snap)
        } catch {
            packages = []
            lastSyncDates = [:]
            errorMessage = error.localizedDescription
            return
        }
        await reloadAccountStates()
        guard accountStates.contains(where: { (channel == nil || $0.key == channel) && $0.value.canSync }) else {
            errorMessage = nil
            return
        }
        do {
            _ = try await Self.fetchMerged(only: channel, forceFull: full) { progress in
                self.packages = progress.packages
                self.errorMessage = progress.errors.isEmpty ? nil : progress.errors.joined(separator: "\n")
                self.lastUpdated = progress.snapshot.updatedAt
                self.updateSyncDates(from: progress.snapshot)
            }
            try Task.checkCancellation()
        } catch {
            // 页面离开、系统取消及 URLSession -999 均保留旧数据，不生成提示。
            guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            if let e = error as? MtopError {
                switch e {
                case .sessionExpired, .noLogin: errorMessage = nil
                default: errorMessage = e.errorDescription
                }
            } else {
                errorMessage = error.localizedDescription
            }
        }
        await reloadAccountStates()
    }

}

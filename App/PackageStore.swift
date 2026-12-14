import Foundation
import CryptoKit
import UserNotifications

@MainActor
final class PackageStore: ObservableObject {
    @Published var packages: [ParcelItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var needsLogin = false
    @Published var lastUpdated: Date?

    // 前台和后台共用同步门禁，防止旧请求覆盖新缓存或重复通知。
    private static var syncInProgress = false

    private static var cacheDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: cacheURL.path))?[.modificationDate] as? Date
    }
    static var cacheURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("packages-cache.json")
    }
    static func loadCache() -> [ParcelItem] {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode([ParcelItem].self, from: data)
        else { return [] }
        return cached
    }
    static func saveCache(_ list: [ParcelItem]) throws {
        let data = try JSONEncoder().encode(list)
        try data.write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    enum Channel: String, CaseIterable, Codable, Identifiable {
        var id: String { rawValue }
        case cainiao, zto, yto
        var title: String {
            switch self { case .cainiao: return "菜鸟"; case .zto: return "中通"; case .yto: return "圆通" }
        }
    }

    @Published private(set) var accountStates: [Channel: AccountSyncState] = [:]
    @Published private(set) var accountStatusLoaded = false
    private static var accountChecks: [Channel: (identity: String, state: AccountSyncState)] = [:]

    func reloadAccountStates() async {
        let keys = await Self.identities()
        accountStates = Dictionary(uniqueKeysWithValues: Channel.allCases.map { channel in
            let check = Self.accountChecks[channel]
            return (channel, AccountSyncState.resolve(identity: keys[channel],
                checkedIdentity: check?.identity, result: check?.state))
        })
        accountStatusLoaded = true
        needsLogin = keys.isEmpty
    }

    var hasAccount: Bool { accountStates.values.contains { $0.hasCredentials } }
    var expiredChannels: [Channel] { Channel.allCases.filter { accountStates[$0] == .expired } }

    func accountDidChange(_ channel: Channel) async {
        Self.accountChecks.removeValue(forKey: channel)
        await reloadAccountStates()
        // The active sync has its own identity guard. Wait for it to finish
        // before requesting the new session's snapshot.
        while Self.syncInProgress {
            do { try await Task.sleep(nanoseconds: 150_000_000) }
            catch { return }
        }
        Self.accountChecks.removeValue(forKey: channel)
        await refresh()
    }

    private struct ChannelCache: Codable {
        let identity: String
        let packages: [ParcelItem]
    }

    private static var channelCacheURL: URL {
        cacheURL.deletingLastPathComponent().appendingPathComponent("packages-channels-v1.json")
    }

    private static func loadChannels() -> [Channel: ChannelCache] {
        guard let data = try? Data(contentsOf: channelCacheURL),
              let cache = try? JSONDecoder().decode([Channel: ChannelCache].self, from: data) else { return [:] }
        return cache
    }

    private static func saveChannels(_ channels: [Channel: ChannelCache]) throws {
        try JSONEncoder().encode(channels).write(to: channelCacheURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func identities() async -> [Channel: String] {
        var keys: [Channel: String] = [:]
        keys[.cainiao] = await MtopClient.shared.accountIdentity()
        if ZTOClient.isLoggedIn {
            // 中通 token 不在普通同步中轮换；绑定 token 可避免账号切换串缓存。
            keys[.zto] = digest(ZTOClient.token)
        }
        if YTOClient.isLoggedIn {
            // 圆通普通请求可能续签 token，使用登录时保存的手机号作为账号标识。
            let phone = YTOClient.phone
            keys[.yto] = digest(phone.isEmpty ? YTOClient.token : phone)
        }
        return keys
    }

    struct FetchResult {
        var packages: [ParcelItem]
        var errors: [String]
    }

    private enum Outcome {
        case success([ParcelItem])
        case failed(String, needsLogin: Bool)
        case skipped
    }

    private static func fetch(_ channel: Channel, enabled: Bool) async throws -> Outcome {
        guard enabled else { return .skipped }
        do {
            try Task.checkCancellation()
            let items: [ParcelItem]
            switch channel {
            case .cainiao: items = try await MtopClient.shared.packages()
            case .zto:
                let result = try await ZTOClient.shared.parcels()
                items = result.receive + result.sent
            case .yto:
                let result = try await YTOClient.shared.parcels()
                items = result.receive + result.sent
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
    static func fetchMerged() async throws -> FetchResult {
        try Task.checkCancellation()
        let keys = await identities()
        try Task.checkCancellation()
        guard !keys.isEmpty else { throw MtopError.noLogin }
        let previous = loadChannels()
        let eligible = Set(keys.keys.filter { channel in
            let check = accountChecks[channel]
            return AccountSyncState.resolve(identity: keys[channel],
                checkedIdentity: check?.identity, result: check?.state).canSync
        })
        guard !eligible.isEmpty else { throw MtopError.sessionExpired }
        async let cainiao = fetch(.cainiao, enabled: eligible.contains(.cainiao))
        async let zto = fetch(.zto, enabled: eligible.contains(.zto))
        async let yto = fetch(.yto, enabled: eligible.contains(.yto))
        let outcomes: [(Channel, Outcome)] = try await [(.cainiao, cainiao), (.zto, zto), (.yto, yto)]
        try Task.checkCancellation()
        let current = await identities()
        try Task.checkCancellation()
        guard current == keys else { throw MtopError.api("账号已变更，请重新同步") }
        var channels: [Channel: ChannelCache] = [:]
        var errors: [String] = []
        var succeeded = 0
        for (channel, outcome) in outcomes {
            guard let key = keys[channel] else { continue }
            switch outcome {
            case .success(let items):
                accountChecks[channel] = (key, .verified)
                channels[channel] = ChannelCache(identity: key, packages: items)
                succeeded += 1
            case .failed(let message, let login):
                accountChecks[channel] = (key, login ? .expired : .failed)
                if !login { errors.append(message) }
                if let old = previous[channel], old.identity == key { channels[channel] = old }
            case .skipped:
                if let old = previous[channel], old.identity == key { channels[channel] = old }
            }
        }
        guard succeeded > 0 else {
            if errors.isEmpty { throw MtopError.sessionExpired }
            throw MtopError.api(errors.joined(separator: "\n"))
        }
        // On first upgrade, the legacy merged cache has no verifiable per-channel identity.
        // If an enabled channel fails before its first new snapshot, keep the old aggregate.
        if channels.count < keys.count, previous.isEmpty, !loadCache().isEmpty {
            throw MtopError.api((errors + ["首次升级同步未完整完成，保留旧缓存"]).joined(separator: "\n"))
        }
        let ca = channels[.cainiao]?.packages ?? []
        let carrier = (channels[.zto]?.packages ?? []) + (channels[.yto]?.packages ?? [])
        let received = ParcelMerger.merge(cainiao: ca.filter { $0.isSentParcel != true },
                                          carriers: carrier.filter { $0.isSentParcel != true })
        var sentSeen = Set<String>()
        let sent = (ca + carrier).filter {
            $0.isSentParcel == true && sentSeen.insert($0.mailNo.uppercased()).inserted
        }
        try Task.checkCancellation()
        try saveChannels(channels)
        return FetchResult(packages: received + sent, errors: errors)
    }

    /// 后台检查：拉最新列表，和缓存对比，新到站发通知。
    static func backgroundCheck() async -> Bool {
        guard !syncInProgress else { return false }
        syncInProgress = true
        defer { syncInProgress = false }
        do {
            let hadCache = cacheDate != nil
            let old = loadCache()
            let fresh = try await fetchMerged().packages
            try Task.checkCancellation()
            try saveCache(fresh)
            if hadCache { notify(old: old, new: fresh) }
            return true
        } catch {
            return false
        }
    }

    static func notify(old: [ParcelItem], new: [ParcelItem]) {
        let oldCodes = Dictionary(old.map { ($0.mailNo, $0.pickupCode) },
                                  uniquingKeysWith: { first, second in
                                      second.isEmpty ? first : second
                                  })
        let oldArrived = Set(old.filter { $0.isArrived }.map(\.mailNo))
        for pkg in new where !pkg.isSigned && pkg.isSentParcel != true {
            let newCode = !pkg.pickupCode.isEmpty && (oldCodes[pkg.mailNo] ?? "") != pkg.pickupCode
            let newArrived = pkg.isArrived && !oldArrived.contains(pkg.mailNo)
            guard newCode || newArrived else { continue }
            let content = UNMutableNotificationContent()
            content.title = "包裹到站"
            content.body = "\(pkg.company) \(pkg.title)"
                + (pkg.pickupCode.isEmpty ? " 取件码见短信" : " 取件码 \(pkg.pickupCode)")
                + (pkg.station.isEmpty ? "" : "（\(pkg.station)）")
            content.sound = .default
            let req = UNNotificationRequest(identifier: "arrive-\(pkg.mailNo)",
                                            content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }

    init() {
        packages = Self.loadCache()
        lastUpdated = Self.cacheDate
    }

    func refresh() async {
        await reloadAccountStates()
        guard accountStates.values.contains(where: { $0.canSync }) else {
            errorMessage = nil
            return
        }
        guard !isLoading, !Self.syncInProgress else { return }
        isLoading = true
        Self.syncInProgress = true
        defer {
            isLoading = false
            Self.syncInProgress = false
        }
        do {
            let hadCache = Self.cacheDate != nil
            let old = Self.loadCache()
            let result = try await Self.fetchMerged()
            try Task.checkCancellation()
            try Self.saveCache(result.packages)
            if hadCache { Self.notify(old: old, new: result.packages) }
            packages = result.packages
            errorMessage = result.errors.isEmpty ? nil : result.errors.joined(separator: "\n")
            lastUpdated = Self.cacheDate ?? Date()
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

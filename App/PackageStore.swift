import Foundation
import UserNotifications
import WidgetKit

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
        WidgetData.write(list)
        WidgetCenter.shared.reloadAllTimelines()
    }

    struct FetchResult {
        var packages: [ParcelItem]
        var errors: [String]
        var cainiaoNeedsLogin: Bool
    }

    /// 菜鸟 + 中通 + 圆通合并拉取。单家失败不拖垮其他家，错误汇总展示；
    /// 三家全失败（且至少一家尝试过）才抛错，避免覆盖有效缓存。
    static func fetchMerged() async throws -> FetchResult {
        try Task.checkCancellation()
        var errors: [String] = []
        var needsLogin = false
        var succeeded = 0

        var cainiao: [ParcelItem] = []
        do {
            cainiao = try await MtopClient.shared.packages()
            succeeded += 1
            // needSms 件补真实取件码：凭登录态取 pickUpToken 查驿站待取件。
            if cainiao.contains(where: { $0.codeHidden }) {
                do {
                    let codes = try await MtopClient.shared.stationPickupCodes()
                    for i in cainiao.indices {
                        if let hit = codes[cainiao[i].mailNo.uppercased()] {
                            cainiao[i].pickupCode = hit.code
                            cainiao[i].codeHidden = false
                            if cainiao[i].station.isEmpty { cainiao[i].station = hit.station }
                        }
                    }
                } catch {
                    try RequestCancellation.rethrowIfCancelled(error)
                    errors.append("菜鸟取件码：" + ((error as? MtopError)?.errorDescription
                                                 ?? error.localizedDescription))
                }
            }
        } catch let e as MtopError {
            try RequestCancellation.rethrowIfCancelled(e)
            if case .noLogin = e { needsLogin = true }
            if case .sessionExpired = e { needsLogin = true }
            errors.append("菜鸟：" + (e.errorDescription ?? "失败"))
        } catch {
            try RequestCancellation.rethrowIfCancelled(error)
            errors.append("菜鸟：" + error.localizedDescription)
        }

        var carrierReceive: [ParcelItem] = []
        var carrierSent: [ParcelItem] = []
        try Task.checkCancellation()
        if ZTOClient.isLoggedIn {
            do {
                let result = try await ZTOClient.shared.parcels()
                carrierReceive += result.receive
                carrierSent += result.sent
                succeeded += 1
            } catch {
                try RequestCancellation.rethrowIfCancelled(error)
                errors.append((error as? CarrierError)?.errorDescription
                              ?? "中通：" + error.localizedDescription)
            }
        }
        try Task.checkCancellation()
        if YTOClient.isLoggedIn {
            do {
                let result = try await YTOClient.shared.parcels()
                carrierReceive += result.receive
                carrierSent += result.sent
                succeeded += 1
            } catch {
                try RequestCancellation.rethrowIfCancelled(error)
                errors.append((error as? CarrierError)?.errorDescription
                              ?? "圆通：" + error.localizedDescription)
            }
        }

        try Task.checkCancellation()
        guard succeeded > 0 else {
            throw MtopError.api(errors.joined(separator: "\n"))
        }
        let merged = ParcelMerger.merge(cainiao: cainiao, carriers: carrierReceive)
        return FetchResult(packages: merged + carrierSent,
                           errors: errors,
                           cainiaoNeedsLogin: needsLogin)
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
            needsLogin = result.cainiaoNeedsLogin
            errorMessage = result.errors.isEmpty ? nil : result.errors.joined(separator: "\n")
            lastUpdated = Self.cacheDate ?? Date()
        } catch {
            // 页面离开、系统取消及 URLSession -999 均保留旧数据，不生成提示。
            guard !Task.isCancelled, !RequestCancellation.isCancellation(error) else { return }
            if let e = error as? MtopError {
                if case .noLogin = e { needsLogin = true }
                if case .sessionExpired = e { needsLogin = true }
                errorMessage = e.errorDescription
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

}

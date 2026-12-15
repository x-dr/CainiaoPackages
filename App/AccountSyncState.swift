import Foundation

/// Credential presence is not proof of a valid remote session.
/// Results are scoped to the identity that was actually queried.
enum AccountSyncState: String, Codable, Equatable {
    case notLoggedIn
    case saved
    case verified
    case expired
    case failed

    var hasCredentials: Bool { self != .notLoggedIn }
    var canSync: Bool { hasCredentials && self != .expired }
    var title: String {
        switch self {
        case .notLoggedIn: return "未登录"
        case .saved: return "待验证"
        case .verified: return "同步成功"
        case .expired: return "登录过期"
        case .failed: return "同步失败"
        }
    }

    static func resolve(identity: String?, checkedIdentity: String?, result: Self?) -> Self {
        guard let identity else { return .notLoggedIn }
        guard identity == checkedIdentity, let result else { return .saved }
        return result
    }
}

// Explicit provider codes on authenticated requests, not ordinary transport errors.
enum CarrierSessionStatus {
    static func ztoExpired(httpStatus: Int, code: String, authenticated: Bool) -> Bool {
        authenticated && (httpStatus == 401 || ["S208", "S209"].contains(code.uppercased()))
    }

    static func ytoExpired(httpStatus: Int, code: String, authenticated: Bool) -> Bool {
        authenticated && (httpStatus == 401 || code == "10001")
    }
}


/// Persistent checks are bound to the exact account identity, never the raw credential.
struct AccountCheck: Codable, Equatable {
    let identity: String
    let state: AccountSyncState
    let checkedAt: Date
    let lastSuccess: Date?
}

enum SessionLedger {
    private static let lock = NSLock()
    private static let storageKey = "accountChecks.v2"
    private static func read() -> [String: AccountCheck] {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: AccountCheck].self, from: data)) ?? [:]
    }
    static func check(_ channel: String) -> AccountCheck? {
        lock.lock(); defer { lock.unlock() }
        return read()[channel]
    }
    static func state(_ channel: String, identity: String?) -> AccountSyncState {
        let previous = check(channel)
        return AccountSyncState.resolve(identity: identity, checkedIdentity: previous?.identity, result: previous?.state)
    }
    static func record(_ channel: String, identity: String, state: AccountSyncState) {
        lock.lock(); defer { lock.unlock() }
        var entries = read()
        let old = entries[channel]
        let success = state == .verified ? Date() : (old?.identity == identity ? old?.lastSuccess : nil)
        entries[channel] = AccountCheck(identity: identity, state: state, checkedAt: Date(), lastSuccess: success)
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: storageKey) }
    }
    static func reset(_ channel: String) {
        lock.lock(); defer { lock.unlock() }
        var entries = read()
        entries.removeValue(forKey: channel)
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: storageKey) }
    }
}

/// Stable identity keys are calculated by the clients; selection never borrows another account's snapshot.
struct ChannelSnapshot: Codable {
    let identity: String
    let packages: [ParcelItem]
    var updatedAt: Date? = nil
}

enum AccountCachePolicy {
    static func matching(_ snapshots: [String: ChannelSnapshot], identities: [String: String]) -> [String: ChannelSnapshot] {
        snapshots.filter { identities[$0.key] == $0.value.identity }
    }
}

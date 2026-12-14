import Foundation

/// Credential presence is not proof of a valid remote session.
/// Results are scoped to the identity that was actually queried.
enum AccountSyncState: Equatable {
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

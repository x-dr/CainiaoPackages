import Foundation

/// App 与小组件共享数据（App Group）。
struct WidgetParcel: Codable, Identifiable, Equatable {
    var mailNo: String
    var title: String
    var pickupCode: String
    var codeHidden: Bool
    var station: String
    var company: String? = nil
    var id: String { mailNo }
}

struct WidgetSnapshot: Codable, Equatable {
    let parcels: [WidgetParcel]
    let updatedAt: Date
}

enum WidgetReadState {
    case ready(WidgetSnapshot)
    case notSynced
    case unavailable
    case unreadable

    var diagnostic: String {
        switch self {
        case .ready(let snapshot): return "共享数据已写入 · 待取件 \(snapshot.parcels.count) 件"
        case .notSynced: return "尚未同步，请刷新包裹"
        case .unavailable: return "App Group 不可用，请检查 App 与小组件签名"
        case .unreadable: return "共享数据读取失败，请重新同步"
        }
    }
}

enum WidgetData {
    // Both targets receive the identical value from their built Info.plist.
    // Do not guess among other accessible groups or write into unrelated containers.
    static var groupID: String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "CainiaoAppGroup") as? String,
           configured.hasPrefix("group."), !configured.contains("$(") {
            return configured
        }
        return "group.com.example.cainiaopackages"
    }
    static let kind = "CainiaoWidget"
    private static let fileName = "arrived-parcels-v1.json"

    static func snapshot(_ list: [ParcelItem], updatedAt: Date) -> WidgetSnapshot {
        var seen = Set<String>()
        let arrived = list
            .filter { $0.isArrived && !$0.isSigned && $0.isSentParcel != true }
            .filter { seen.insert($0.mailNo.uppercased()).inserted }
            .map {
                WidgetParcel(mailNo: $0.mailNo, title: $0.title,
                             pickupCode: $0.pickupCode, codeHidden: $0.codeHidden,
                             station: $0.station, company: $0.company)
            }
        return WidgetSnapshot(parcels: arrived, updatedAt: updatedAt)
    }

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent(fileName)
    }

    // Atomic file avoids a reader seeing partially written data and avoids
    // relying on cross-process UserDefaults propagation.
    static func save(_ snapshot: WidgetSnapshot, to url: URL) throws {
        try JSONEncoder().encode(snapshot).write(to: url,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func read(from url: URL) -> WidgetReadState {
        do {
            let data = try Data(contentsOf: url)
            return .ready(try JSONDecoder().decode(WidgetSnapshot.self, from: data))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .notSynced
        } catch {
            return .unreadable
        }
    }

    @discardableResult
    static func write(_ list: [ParcelItem], updatedAt: Date = Date()) -> Bool {
        guard let url = fileURL else { return false }
        do {
            let next = snapshot(list, updatedAt: updatedAt)
            if case .ready(let current) = read(from: url), current == next { return true }
            try save(next, to: url)
            return true
        } catch { return false }
    }

    static func read() -> WidgetReadState {
        guard let url = fileURL else { return .unavailable }
        return read(from: url)
    }
}

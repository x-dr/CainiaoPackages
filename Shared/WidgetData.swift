import Foundation

/// App 与小组件共享数据（App Group）。
struct WidgetParcel: Codable, Identifiable {
    var mailNo: String
    var title: String
    var pickupCode: String
    var codeHidden: Bool
    var station: String
    var id: String { mailNo }
}

enum WidgetData {
    static let groupID = "group.com.example.cainiaopackages"
    private static let key = "arrivedParcels"

    static func write(_ list: [ParcelItem]) {
        let arrived = list.filter { $0.isArrived && !$0.isSigned && $0.isSentParcel != true }
            .map {
                WidgetParcel(mailNo: $0.mailNo, title: $0.title,
                             pickupCode: $0.pickupCode, codeHidden: $0.codeHidden,
                             station: $0.station)
            }
        guard let defaults = UserDefaults(suiteName: groupID),
              let data = try? JSONEncoder().encode(arrived) else { return }
        defaults.set(data, forKey: key)
        defaults.set(Date(), forKey: "updatedAt")
    }

    static func read() -> [WidgetParcel] {
        guard let defaults = UserDefaults(suiteName: groupID),
              let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([WidgetParcel].self, from: data)
        else { return [] }
        return list
    }
}

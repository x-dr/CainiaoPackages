import WidgetKit
import SwiftUI

struct ArrivedEntry: TimelineEntry {
    let date: Date
    let parcels: [WidgetParcel]
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ArrivedEntry {
        ArrivedEntry(date: Date(), parcels: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (ArrivedEntry) -> Void) {
        completion(ArrivedEntry(date: Date(), parcels: WidgetData.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ArrivedEntry>) -> Void) {
        let entry = ArrivedEntry(date: Date(), parcels: WidgetData.read())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct CainiaoWidgetView: View {
    var entry: ArrivedEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "shippingbox.fill").foregroundStyle(.green)
                Text("待取件 \(entry.parcels.count)")
                    .font(.headline)
                Spacer()
            }
            if entry.parcels.isEmpty {
                Text("暂无待取包裹")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(entry.parcels.prefix(family == .systemSmall ? 2 : 4)) { p in
                    HStack {
                        Text(p.title.isEmpty ? p.mailNo : p.title)
                            .font(.caption).lineLimit(1)
                            .privacySensitive()
                        Spacer()
                        Text(p.pickupCode.isEmpty ? "见短信" : p.pickupCode)
                            .font(.caption.bold().monospaced())
                            .foregroundStyle(p.pickupCode.isEmpty ? .orange : .green)
                            .privacySensitive()
                    }
                }
                Spacer()
            }
        }
        .widgetBackground()
    }
}

struct CainiaoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CainiaoWidget", provider: Provider()) { entry in
            CainiaoWidgetView(entry: entry)
        }
        .configurationDisplayName("待取件")
        .description("显示待取包裹和取件码")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

@main
struct CainiaoWidgetBundle: WidgetBundle {
    var body: some Widget {
        CainiaoWidget()
    }
}

extension View {
    @ViewBuilder
    func widgetBackground() -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(.background, for: .widget)
        } else {
            background(Color(.systemBackground))
        }
    }
}

import WidgetKit
import SwiftUI

struct ArrivedEntry: TimelineEntry {
    let date: Date
    let state: WidgetReadState
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ArrivedEntry {
        ArrivedEntry(date: Date(), state: .notSynced)
    }

    func getSnapshot(in context: Context, completion: @escaping (ArrivedEntry) -> Void) {
        completion(ArrivedEntry(date: Date(), state: WidgetData.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ArrivedEntry>) -> Void) {
        let entry = ArrivedEntry(date: Date(), state: WidgetData.read())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct CainiaoWidgetView: View {
    var entry: ArrivedEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox.fill").foregroundStyle(.green)
                if case .ready(let snapshot) = entry.state {
                    Text("待取件 \(snapshot.parcels.count)").font(.headline)
                } else {
                    Text("待取件").font(.headline)
                }
                Spacer(minLength: 0)
            }
            switch entry.state {
            case .ready(let snapshot):
                if snapshot.parcels.isEmpty {
                    Text("暂无待取包裹").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.parcels.prefix(family == .systemMedium ? 4 : 2)) { p in
                        HStack(spacing: 5) {
                            Text(p.title.isEmpty ? (p.company.flatMap { $0.isEmpty ? nil : $0 } ?? p.mailNo) : p.title)
                                .font(.caption).lineLimit(1)
                                .privacySensitive()
                            Spacer(minLength: 2)
                            Text(p.pickupCode.isEmpty ? "待获取" : p.pickupCode)
                                .font(.caption.bold().monospaced())
                                .foregroundStyle(p.pickupCode.isEmpty ? .orange : .green)
                                .privacySensitive()
                        }
                    }
                }
                Spacer(minLength: 0)
                if family != .accessoryRectangular {
                    HStack(spacing: 4) {
                        Text("更新")
                        Text(snapshot.updatedAt, style: .time).monospacedDigit()
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            case .notSynced:
                Text("打开 App 刷新包裹").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            case .unavailable:
                Text("共享权限不可用").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("请检查 App 与小组件签名").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            case .unreadable:
                Text("共享数据读取失败，请刷新").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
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

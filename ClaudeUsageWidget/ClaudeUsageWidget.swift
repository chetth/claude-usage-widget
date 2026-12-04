import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot?
}

/// Reads the snapshot written by the menu bar app. The widget itself never contacts the network.
struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        let snapshot = context.isPreview ? UsageSnapshot.placeholder : SnapshotStore.shared.load() ?? .placeholder
        completion(UsageEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        let snapshot = SnapshotStore.shared.load()
        // Besides "now", render an entry just after each upcoming reset so an expired window is
        // shown as reset rather than with its old percentage.
        let resets = (snapshot?.limits ?? [])
            .compactMap(\.resetsAt)
            .filter { $0 > now && $0 < now.addingTimeInterval(6 * 3600) }
            .map { $0.addingTimeInterval(1) }
        let entries = Set([now] + resets).sorted().map { UsageEntry(date: $0, snapshot: snapshot) }
        // The app asks for a reload when numbers change; this is the fallback cadence.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry

    var body: some View {
        UsageWidgetContent(entry: entry, isSmall: family == .systemSmall)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

/// The widget's layout, independent of the WidgetKit environment so it can be rendered on its own.
struct UsageWidgetContent: View {
    let entry: UsageEntry
    let isSmall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let snapshot = entry.snapshot, !snapshot.limits.isEmpty {
                // Small: two rows with the reset time underneath. Medium: three rows, reset time inline.
                ForEach(snapshot.limits.prefix(isSmall ? 2 : 3)) { limit in
                    LimitRow(limit: limit, date: entry.date, resetPlacement: isSmall ? .below : .inline)
                }
            } else {
                Text(entry.snapshot == nil ? "Open the Claude Usage app to load data." : "No active limit windows.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "gauge.with.needle")
            Text("Claude").fontWeight(.semibold)
            if !isSmall, let plan = entry.snapshot?.planDisplayName {
                Text(plan).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let snapshot = entry.snapshot {
                Text(snapshot.fetchedAt, style: .time)
                    .foregroundStyle(snapshot.isStale(at: entry.date) ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
            }
        }
        .font(.caption)
    }
}

struct ClaudeUsageWidget: Widget {
    static let kind = "ClaudeUsageWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: UsageProvider()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("Claude Usage")
        .description("Session and weekly plan limits for your Claude account.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct ClaudeUsageWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClaudeUsageWidget()
    }
}

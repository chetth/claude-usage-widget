import SwiftUI

@main
struct ClaudeUsageApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            MenuView(store: store)
        } label: {
            MenuBarLabel(snapshot: store.snapshot)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Menu bar item: the session percentage, or a warning glyph when any limit is nearly exhausted.
private struct MenuBarLabel: View {
    let snapshot: UsageSnapshot?

    var body: some View {
        let now = Date()
        let active = snapshot?.limits.filter { !$0.hasReset(at: now) } ?? []
        let critical = active.contains { $0.severity == .critical }
        Image(systemName: critical ? "exclamationmark.triangle.fill" : "gauge.with.needle")
        if let headline = active.first(where: { $0.group == .session }) ?? active.first {
            Text("\(Int(headline.percent.rounded()))%")
        }
    }
}

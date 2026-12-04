import ServiceManagement
import SwiftUI

struct MenuView: View {
    @ObservedObject var store: UsageStore
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            // Re-evaluate once a minute so "reset" states and staleness stay current while open.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                content(at: context.date)
            }
            if let message = store.errorMessage ?? loginItemError {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            controls
        }
        .padding(14)
        .frame(width: 300)
    }

    private var header: some View {
        HStack {
            Text("Claude usage").font(.headline)
            if let plan = store.snapshot?.planDisplayName {
                Text(plan)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Spacer()
            if store.isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh now")
            }
        }
    }

    @ViewBuilder
    private func content(at date: Date) -> some View {
        if let snapshot = store.snapshot {
            if snapshot.limits.isEmpty {
                Text("No active limit windows reported.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(snapshot.limits) { limit in
                VStack(alignment: .leading, spacing: 2) {
                    LimitRow(limit: limit, date: date)
                    if let resetsAt = limit.resetsAt, !limit.hasReset(at: date) {
                        Text(resetsAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Text("Updated \(snapshot.fetchedAt.formatted(date: .omitted, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(snapshot.isStale(at: date) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        } else if store.errorMessage == nil {
            Text("Loading usage…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Refresh every", selection: $store.refreshInterval) {
                ForEach(UsageStore.intervalChoices, id: \.self) { seconds in
                    Text("\(Int(seconds / 60)) min").tag(seconds)
                }
            }
            .pickerStyle(.menu)

            Toggle("Launch at login", isOn: $launchesAtLogin)
                .onChange(of: launchesAtLogin) { _, enabled in
                    setLaunchAtLogin(enabled)
                }

            HStack {
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .font(.callout)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemError = nil
        } catch {
            loginItemError = "Could not change login item: \(error.localizedDescription)"
            launchesAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

import AppKit
import Combine
import WidgetKit

/// Polls usage on a timer, publishes it to the menu, and hands it to the widget via `SnapshotStore`.
@MainActor
final class UsageStore: ObservableObject {
    static let intervalDefaultsKey = "refreshIntervalSeconds"
    static let intervalChoices: [TimeInterval] = [120, 300, 900]

    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isRefreshing = false
    @Published var refreshInterval: TimeInterval {
        didSet {
            UserDefaults.standard.set(refreshInterval, forKey: Self.intervalDefaultsKey)
            startPolling()
        }
    }

    private let fetcher = UsageFetcher()
    private let store = SnapshotStore.shared
    private var pollTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var lastWidgetReload = Date.distantPast

    init() {
        let saved = UserDefaults.standard.double(forKey: Self.intervalDefaultsKey)
        refreshInterval = Self.intervalChoices.contains(saved) ? saved : 300
        snapshot = store.load()
        startPolling()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.startPolling() }
        }
    }

    /// (Re)starts the loop with an immediate refresh.
    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                guard let interval = self?.refreshInterval else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let fresh = try await fetcher.fetch()
            let changed = fresh.limits != snapshot?.limits || fresh.plan != snapshot?.plan
            snapshot = fresh
            errorMessage = nil
            try store.save(fresh)
            reloadWidgetIfNeeded(changed: changed)
        } catch {
            // Keep showing the last good snapshot; its age is visible in the UI.
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// WidgetKit budgets reloads, so only ask for one when the numbers moved or the widget is getting old.
    private func reloadWidgetIfNeeded(changed: Bool) {
        guard changed || Date().timeIntervalSince(lastWidgetReload) > 30 * 60 else { return }
        lastWidgetReload = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

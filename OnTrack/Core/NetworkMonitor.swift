import Foundation
import Network
import Observation

/// Watches the phone's connection, so the app can say "No connection" instead of just looking empty.
@MainActor
@Observable
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    /// False once the phone has had no route to the internet for a moment. Starts true, so a cold
    /// launch never flashes the banner.
    private(set) var isOnline = true

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var pendingOffline: Task<Void, Never>?

    private init() {
        #if DEBUG
        // The simulator shares the Mac's connection. Launching with `-forceOffline YES` shows the
        // offline state without unplugging anything.
        if UserDefaults.standard.bool(forKey: "forceOffline") {
            isOnline = false
            return
        }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            Task { @MainActor in self?.update(reachable: reachable) }
        }
        monitor.start(queue: DispatchQueue(label: "com.blakeMatt.OnTrack.network"))
    }

    private func update(reachable: Bool) {
        pendingOffline?.cancel()
        pendingOffline = nil
        if reachable {
            isOnline = true
        } else {
            // A hand-over between Wi-Fi and mobile data reports "no route" for an instant. Wait before
            // saying so, or the banner flickers.
            pendingOffline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.isOnline = false
            }
        }
    }
}

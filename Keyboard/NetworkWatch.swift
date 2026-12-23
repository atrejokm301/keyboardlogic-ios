import Foundation
import Network

/// Whether the iPhone has the internet right now (build 36, for "ElevenLabs+"): with none, Parakeet dictates
/// from the tap, instead of ElevenLabs failing after its 4 s connection limit first. Before the first answer
/// (just after the keyboard opened), it counts as online: ElevenLabs is tried, and Parakeet still takes over
/// if it fails.
@MainActor
final class NetworkWatch {
    static let shared = NetworkWatch()

    private let monitor = NWPathMonitor()
    private var started = false
    private(set) var status: NWPath.Status?

    private init() {}

    /// Starts watching (once per keyboard process). Answers come on the main queue.
    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let status = path.status
            DispatchQueue.main.async { self?.status = status }
        }
        monitor.start(queue: .main)
    }

    /// Known to be offline. Unknown or "requires connection" (a VPN on demand) count as online.
    var isOffline: Bool { status == .unsatisfied }

    /// For the log: "online", "offline", "unknown".
    var line: String {
        switch status {
        case .satisfied?: return "online"
        case .unsatisfied?: return "offline"
        case .requiresConnection?: return "needs a connection"
        case nil: return "unknown"
        @unknown default: return "unknown"
        }
    }
}

import Foundation

/// Identifiers shared by the app and the keyboard: the App Group (settings, keys, models, words, logs), the app's link
/// and the signals between the two. They have to match `project.yml`: change them in both places.
public enum MicTestIDs {
    public static let appGroup = "group.com.example.keyboardlogic"
    public static let urlScheme = "keyboardlogic"
    public static let captureRequest = "com.example.keyboardlogic.capture-request"
    public static let captureDone = "com.example.keyboardlogic.capture-done"
    public static let captureStop = "com.example.keyboardlogic.capture-stop"
}

/// Small text files in `Library/MicTestState` of the App Group container. Files (unlike UserDefaults)
/// are visible to the other process immediately, which matters for a 1-second heartbeat and a
/// per-request ID. Build 2 kept them at the container root, which devicectl cannot read.
public struct SharedState {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func appGroup(_ identifier: String) -> SharedState? {
        MicTestFolders.container(identifier).map(inContainer)
    }

    public static func inContainer(_ container: URL) -> SharedState {
        SharedState(directory: MicTestFolders.state(inContainer: container))
    }

    public func writeHeartbeat(_ time: Double) throws { try write(String(time), to: "session-heartbeat") }
    public func heartbeat() -> Double? { read("session-heartbeat").flatMap(Double.init) }
    public func clearHeartbeat() { remove("session-heartbeat") }

    public func writeRequestID(_ id: String) throws { try write(id, to: "capture-request-id") }
    public func requestID() -> String? { read("capture-request-id") }

    func write(_ text: String, to name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    func read(_ name: String) -> String? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}

/// The Darwin "capture-request" signal is public: any app can post it. The app therefore records
/// only for a fresh request ID that the keyboard wrote into the private App Group first.
public enum CaptureRequestGate {
    public static func shouldAccept(requestID: String?, lastHandled: String?) -> Bool {
        guard let requestID, !requestID.isEmpty else { return false }
        return requestID != lastHandled
    }
}

/// Explains a test that left a "pending" marker behind and never finished.
public enum PendingVerdict {
    public static func explain(markerPID: Int32?, currentPID: Int32) -> String {
        guard let markerPID else { return "The test never finished (cause unknown)" }
        return markerPID == currentPID
            ? "The test was abandoned before it finished (the keyboard itself stayed alive)"
            : "The keyboard's process ended during the test (a crash, or iOS stopped it)"
    }
}

/// Posts a system-wide Darwin notification (no payload). Any process can post or observe these.
public enum DarwinSignal {
    public static func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }
}

/// Calls `handler` each time the Darwin notification `name` is posted. Stops observing on deinit.
public final class DarwinObserver {
    public let name: String
    private let handler: () -> Void

    public init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue().handler()
            },
            name as CFString,
            nil,
            .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           Unmanaged.passUnretained(self).toOpaque(),
                                           CFNotificationName(name as CFString), nil)
    }
}

public enum Heartbeat {
    /// The app's recording session counts as alive when its last beat is at most `maxAge`
    /// seconds old. A beat up to 1 s in the future is tolerated (clock jitter).
    public static func isAlive(lastBeat: Double?, now: Double, maxAge: Double = 3) -> Bool {
        guard let lastBeat, lastBeat > 0 else { return false }
        let age = now - lastBeat
        return age >= -1 && age <= maxAge
    }

    /// One log line about the app's session as the keyboard sees it.
    public static func describe(lastBeat: Double?, now: Double, maxAge: Double = 3) -> String {
        guard let lastBeat, lastBeat > 0 else { return "no heartbeat from the app (its session is off)" }
        let verdict = isAlive(lastBeat: lastBeat, now: now, maxAge: maxAge) ? "live" : "NOT live"
        // A beat slightly in the future (clock jitter) reads as "0.0 s ago", not "-0.3 s ago".
        return String(format: "the app's last heartbeat was %.1f s ago → %@", max(0, now - lastBeat), verdict)
    }
}

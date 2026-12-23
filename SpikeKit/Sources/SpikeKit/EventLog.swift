import Foundation

/// Where the test keeps its files inside the App Group container. Xcode's devicectl can copy only
/// `Library/` off the iPhone, so everything new lives there.
public enum MicTestFolders {
    public static func container(_ group: String = MicTestIDs.appGroup) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// Event logs, the keyboard's report and the one-time snapshot of build 2's files. Kept apart
    /// from the results folder, so "Delete saved" removes recordings but not the logs.
    public static func logs(inContainer container: URL) -> URL {
        container.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("MicTestLogs", isDirectory: true)
    }

    /// The app's heartbeat and the keyboard's request ID. Build 2 kept these at the container root.
    public static func state(inContainer container: URL) -> URL {
        container.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("MicTestState", isDirectory: true)
    }
}

/// The log files' names, shared by the keyboard and the app.
public enum LogFiles {
    public static let keyboard = "log-keyboard.txt"
    public static let app = "log-app.txt"
    public static let report = "report.txt"
    /// Small enough for the keyboard to read a whole log at start-up quickly (about 30 test runs).
    public static let smallCap = 64 * 1024
    /// Build 25: the keyboard's own log keeps more. At 64 KB it held about 180 lines, too
    /// little to look back on a problem.
    public static let keyboardCap = 256 * 1024
}

/// A small append-only text log that survives the keyboard's screen being rebuilt and the app being
/// suspended. One line per event: "<ISO-8601 UTC time> <text>". Never holds audio.
public struct EventLog {
    public struct Entry: Equatable {
        public let date: Date
        public let text: String
    }

    public let file: URL
    /// Past this size the oldest half is dropped.
    public let maxBytes: Int

    public init(file: URL, maxBytes: Int = 256 * 1024) {
        self.file = file
        self.maxBytes = maxBytes
    }

    public static func appGroup(_ name: String, group: String = MicTestIDs.appGroup,
                                maxBytes: Int = 256 * 1024) -> EventLog? {
        MicTestFolders.container(group).map { inContainer($0, name: name, maxBytes: maxBytes) }
    }

    public static func inContainer(_ container: URL, name: String, maxBytes: Int = 256 * 1024) -> EventLog {
        EventLog(file: MicTestFolders.logs(inContainer: container).appendingPathComponent(name), maxBytes: maxBytes)
    }

    /// Longer lines are cut, so one line can never fill (and, through the trim, wipe) the log.
    public static let maxLineCharacters = 1024

    /// Appends one line; line breaks inside `text` become " ⏎ ". Returns false instead of throwing:
    /// a log must never break the test it describes.
    @discardableResult
    public func append(_ text: String, at date: Date = Date()) -> Bool {
        var flat = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: " ⏎ ")
        if flat.count > Self.maxLineCharacters {
            flat = String(flat.prefix(Self.maxLineCharacters - 1)) + "…"
        }
        let newline = Data([UInt8(ascii: "\n")])
        let line = Data((Self.stamp(date) + " " + flat + "\n").utf8)
        let manager = FileManager.default
        do {
            if manager.fileExists(atPath: file.path) {
                let handle = try FileHandle(forUpdating: file)
                defer { try? handle.close() }
                let end = try handle.seekToEnd()
                if end > 0 {
                    // A process killed mid-write can leave half a line: start on a fresh one.
                    try handle.seek(toOffset: end - 1)
                    let last = try handle.read(upToCount: 1)
                    try handle.seekToEnd()
                    if last != newline { try handle.write(contentsOf: newline) }
                }
                try handle.write(contentsOf: line)
            } else {
                let folder = file.deletingLastPathComponent()
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                Self.excludeFromBackup(folder)
                try line.write(to: file)
            }
        } catch {
            return false
        }
        trimIfNeeded()
        return true
    }

    /// The logs hold times, app states and audio route names (a Bluetooth name can include a
    /// person's name), so they stay out of iCloud backups. Best effort.
    static func excludeFromBackup(_ folder: URL) {
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// All readable entries, oldest first. Lines without a valid time are skipped.
    public func entries() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let formatter = Self.formatter()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { Self.parse($0, formatter) }
    }

    public func entries(since date: Date) -> [Entry] {
        entries().filter { $0.date >= date }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: file)
    }

    /// Keeps roughly the newest half once the file passes `maxBytes`, cut at a line boundary.
    func trimIfNeeded() {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
              size.intValue > maxBytes,
              let data = try? Data(contentsOf: file) else { return }
        let start = data.count - maxBytes / 2
        guard start > 0, let newline = data[start...].firstIndex(of: UInt8(ascii: "\n")) else { return }
        try? Data(data[(newline + 1)...]).write(to: file, options: .atomic)
    }

    public static func stamp(_ date: Date) -> String {
        formatter().string(from: date)
    }

    static func parse(_ line: Substring, _ formatter: ISO8601DateFormatter) -> Entry? {
        guard let space = line.firstIndex(of: " "),
              let date = formatter.date(from: String(line[..<space])) else { return nil }
        return Entry(date: date, text: String(line[line.index(after: space)...]))
    }

    private static func formatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}

/// Build 2 kept the app's heartbeat and the keyboard's last request ID at the container root, which
/// devicectl cannot read. This copies what is there (contents and dates) into the logs folder once,
/// so build 2's last test-2 run can be read off the iPhone. It never changes or deletes those files.
public enum RootStateSnapshot {
    public static let fileName = "build2-root-state.txt"
    public static let names = ["session-heartbeat", "capture-request-id"]

    /// Returns true if it wrote the snapshot now; false if one already exists or writing failed.
    @discardableResult
    public static func takeOnce(container: URL, into folder: URL, by writer: String, now: Date = Date()) -> Bool {
        let manager = FileManager.default
        let target = folder.appendingPathComponent(fileName)
        guard !manager.fileExists(atPath: target.path) else { return false }
        var lines = ["Snapshot of the App Group container root, taken \(EventLog.stamp(now)) by \(writer)"]
        for name in names {
            let url = container.appendingPathComponent(name)
            guard let attributes = try? manager.attributesOfItem(atPath: url.path) else {
                lines.append("\(name): missing")
                continue
            }
            let modified = (attributes[.modificationDate] as? Date).map(EventLog.stamp) ?? "unknown"
            let contents = (try? String(contentsOf: url, encoding: .utf8))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? "(unreadable)"
            var line = "\(name): modified \(modified), contents \"\(contents.prefix(120))\""
            if name == "session-heartbeat", let seconds = Double(contents) {
                line += " = \(EventLog.stamp(Date(timeIntervalSince1970: seconds)))"
            }
            lines.append(line)
        }
        let others = ((try? manager.contentsOfDirectory(atPath: container.path)) ?? [])
            .filter { !names.contains($0) }
            .sorted()
        lines.append("Other items at the root: " + (others.isEmpty ? "none" : others.joined(separator: ", ")))
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            EventLog.excludeFromBackup(folder)
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: target, options: .withoutOverwriting)
            return true
        } catch {
            return false
        }
    }
}

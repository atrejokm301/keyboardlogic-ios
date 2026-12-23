import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if os(iOS)
import os
#endif

public enum ProcessMetrics {
    /// Physical footprint in bytes — the number iOS compares against an extension's memory limit.
    public static func footprintBytes() -> UInt64? {
        vmInfo()?.phys_footprint
    }

    /// The most the footprint has been since the process started (the system keeps the high-water mark).
    /// Nil where the system doesn't report one.
    public static func peakFootprintBytes() -> UInt64? {
        guard let peak = vmInfo()?.ledger_phys_footprint_peak, peak > 0 else { return nil }
        return UInt64(peak)
    }

    private static func vmInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    /// Bytes this process can still allocate before iOS kills it (iOS only; nil elsewhere).
    public static func availableBytes() -> UInt64? {
        #if os(iOS)
        let value = os_proc_available_memory()
        return value > 0 ? UInt64(value) : nil
        #else
        return nil
        #endif
    }

    /// User + system CPU seconds this process has used so far.
    public static func cpuSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// CPU use as a percentage of one core. Returns 0 for empty or invalid windows.
    public static func cpuPercent(cpuSeconds: Double, wallSeconds: Double) -> Double {
        guard cpuSeconds.isFinite, wallSeconds.isFinite, wallSeconds > 0, cpuSeconds > 0 else { return 0 }
        return cpuSeconds / wallSeconds * 100
    }

    public static func megabytes(_ bytes: UInt64) -> Double {
        Double(bytes) / 1_048_576
    }

    private static func seconds(_ time: timeval) -> Double {
        Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
    }
}

/// CPU used by this process between `init()` and `percent()`, as a percentage of one core.
public struct CPUWindow {
    private let cpuStart: Double
    private let wallStart: TimeInterval

    public init() {
        cpuStart = ProcessMetrics.cpuSeconds()
        wallStart = ProcessInfo.processInfo.systemUptime
    }

    public func percent() -> Double {
        ProcessMetrics.cpuPercent(cpuSeconds: ProcessMetrics.cpuSeconds() - cpuStart,
                                  wallSeconds: ProcessInfo.processInfo.systemUptime - wallStart)
    }
}

public enum DeviceInfo {
    /// Hardware identifier such as "iPhone18,2" (or "arm64" on a Mac).
    public static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        let capacity = MemoryLayout.size(ofValue: info.machine)
        return withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }
}

/// The most this process's footprint reached between start and stop (build 18: Whisper's real cost on the
/// phone, per dictation). Sampled every 20 ms on its own queue; when the system's high-water mark rose in
/// the meantime, that exact figure is used instead (a short spike between two samples is then not missed).
public final class FootprintWatch: @unchecked Sendable {
    public struct Reading: Equatable, Sendable {
        /// MB at the start, and the most since then.
        public let startMB: Double
        public let peakMB: Double
    }

    private let lock = NSLock()
    private var peak: UInt64 = 0
    private var stopped = false
    private let start: UInt64
    private let systemPeakAtStart: UInt64?
    private let timer: DispatchSourceTimer

    public init(interval: DispatchTimeInterval = .milliseconds(20)) {
        start = ProcessMetrics.footprintBytes() ?? 0
        peak = start
        systemPeakAtStart = ProcessMetrics.peakFootprintBytes()
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "footprint-watch", qos: .utility))
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
    }

    deinit { timer.cancel() }

    private func sample() {
        guard let now = ProcessMetrics.footprintBytes() else { return }
        lock.lock()
        if !stopped { peak = max(peak, now) }
        lock.unlock()
    }

    /// Ends the watch; nil the second time.
    public func stop() -> Reading? {
        timer.cancel()
        let now = ProcessMetrics.footprintBytes() ?? 0
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return nil }
        stopped = true
        var most = max(peak, now)
        if let before = systemPeakAtStart, let after = ProcessMetrics.peakFootprintBytes(), after > before {
            most = max(most, after)
        }
        return Reading(startMB: ProcessMetrics.megabytes(start), peakMB: ProcessMetrics.megabytes(most))
    }
}

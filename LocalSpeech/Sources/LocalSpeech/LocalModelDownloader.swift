import Combine
import FluidAudio
import Foundation
import SpikeKit

/// Downloads the offline models into the store, for the Mic Test app (Step 5). The keyboard never downloads:
/// it only reads what this put there. Files come from Hugging Face: Parakeet Ultra from
/// FluidInference/parakeet-ultra-coreml. A model counts as installed only once every file is there and
/// `installed.json` names its folder, so a download cut short never looks finished.
@MainActor
public final class LocalModelDownloader: ObservableObject {
    public enum Status: Equatable {
        case missing
        case downloading(fraction: Double)
        /// Files there; size in MB.
        case installed(megabytes: Int)
        case failed(String)
    }

    @Published public private(set) var status: [LocalModel: Status] = [:] {
        didSet {
            let downloading = isDownloading
            guard downloading != wasDownloading else { return }
            wasDownloading = downloading
            onDownloadingChange?(downloading)
        }
    }
    /// Told when a download starts and when the last one ends, whatever is on screen then (build 13: the app
    /// keeps the screen awake meanwhile; a download can stall when the screen locks).
    public var onDownloadingChange: ((Bool) -> Void)?
    private var wasDownloading = false
    public var isDownloading: Bool {
        status.values.contains { if case .downloading = $0 { return true } else { return false } }
    }
    /// A line for the app's log per download or removal: model, outcome, seconds, size. Never anything else.
    public var onLine: ((String) -> Void)?

    public let store: LocalModelStore
    private var tasks: [LocalModel: Task<Void, Never>] = [:]

    public init(store: LocalModelStore) {
        self.store = store
        refresh()
    }

    public func refresh() {
        for model in LocalModel.allCases where tasks[model] == nil {
            status[model] = store.sizeMB(model).map { .installed(megabytes: $0) } ?? .missing
        }
    }

    public func download(_ model: LocalModel) {
        guard tasks[model] == nil else { return }
        status[model] = .downloading(fraction: 0)
        let started = Date()
        let store = self.store
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in self?.showProgress(model, fraction) }
        }
        tasks[model] = Task { [weak self] in
            let outcome: String
            do {
                try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
                let fetched = try await Self.fetch(model, into: store, progress: report)
                // Stopped or removed meanwhile: its folders aren't recorded.
                try Task.checkCancellation()
                // The manifest changes on the main thread only, one model at a time.
                try Self.record(fetched, in: store)
                outcome = "done"
            } catch is CancellationError {
                outcome = "cancelled"
            } catch {
                outcome = "failed (\(String(describing: type(of: error))) \((error as NSError).code))"
            }
            guard let self else { return }
            self.tasks[model] = nil
            self.refresh()
            if outcome != "done", self.status[model] == .missing {
                self.status[model] = .failed(outcome == "cancelled" ? "Stopped." : "The download didn't finish. Check the internet and try again.")
            }
            let size = self.store.sizeMB(model).map { "\($0) MB" } ?? "not installed"
            self.onLine?(String(format: "Model download %@: %@ · %.0f s · %@", model.rawValue, outcome,
                                Date().timeIntervalSince(started), size))
        }
    }

    private func showProgress(_ model: LocalModel, _ fraction: Double) {
        guard case .downloading = status[model] else { return }
        status[model] = .downloading(fraction: min(1, max(0, fraction)))
    }

    public func cancel(_ model: LocalModel) {
        tasks[model]?.cancel()
    }

    /// Deletes the model's files (and its line in `installed.json`) from this iPhone.
    public func remove(_ model: LocalModel) {
        tasks[model]?.cancel()
        tasks[model] = nil
        var manifest = store.manifest()
        let folders: [URL]
        switch model {
        case .parakeetUltra:
            manifest.parakeetFolder = nil
            folders = [store.parakeetBase]
        }
        try? store.save(manifest)
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        refresh()
        onLine?("Model removed: \(model.rawValue)")
    }

    /// What a finished download puts in `installed.json`: folders relative to the store.
    struct Fetched: Sendable {
        let model: LocalModel
        let folder: String
    }

    private static func record(_ fetched: Fetched, in store: LocalModelStore) throws {
        var manifest = store.manifest()
        let stamp = ISO8601DateFormatter().string(from: Date())
        switch fetched.model {
        case .parakeetUltra:
            manifest.parakeetFolder = fetched.folder
            manifest.parakeetInstalled = stamp
        }
        try store.save(manifest)
    }

    /// Downloads one model and checks every file is there. Runs off the main thread; writes nothing to the
    /// manifest (`record` does, on the main thread).
    nonisolated static func fetch(_ model: LocalModel, into store: LocalModelStore,
                                  progress: @escaping @Sendable (Double) -> Void) async throws -> Fetched {
        switch model {
        case .parakeetUltra:
            let folder = try await AsrModels.download(
                to: store.parakeetBase.appendingPathComponent("parakeet-ultra", isDirectory: true),
                version: .ultra,
                progressHandler: { progress($0.fractionCompleted) })
            try Task.checkCancellation()
            guard ParakeetTranscriber.filesPresent(in: folder), let relative = store.relative(folder) else {
                throw LocalSpeechError.notInstalled
            }
            return Fetched(model: model, folder: relative)
        }
    }
}

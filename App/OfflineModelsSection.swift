import LocalSpeech
import SpikeKit
import SwiftUI

/// One on-device model: what it's for, and download, progress or remove. Downloaded here into the shared folder,
/// where the keyboard reads it; the keyboard itself never downloads.
struct OfflineModelRow: View {
    let model: LocalModel
    @ObservedObject var downloader: LocalModelDownloader

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(model.shortName).font(.body.weight(.semibold))
                    Text(model.note).font(.footnote).foregroundStyle(Theme.quietInk)
                }
                Spacer(minLength: Theme.Space.sm)
                trailing
            }
            if case .downloading(let fraction) = downloader.status[model] ?? .missing {
                ProgressView(value: fraction)
                Text(fraction < 0.99 ? "Keep the app open; the screen stays on." : "Getting it ready…")
                    .font(.caption).foregroundStyle(Theme.quietInk)
            }
            if case .failed(let message) = downloader.status[model] ?? .missing {
                Text(message).font(.footnote).foregroundStyle(Theme.error)
            }
        }
        .padding(.vertical, Theme.Space.xs)
        .swipeActions {
            if case .installed = downloader.status[model] ?? .missing {
                Button("Remove", role: .destructive) { downloader.remove(model) }
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        switch downloader.status[model] ?? .missing {
        case .missing:
            Button { downloader.download(model) } label: {
                // Not a Label: the row would be ruled off from its words.
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: "arrow.down")
                    Text("\(model.downloadMB) MB")
                }
            }
            .pillButton()
                .accessibilityLabel("Download \(model.shortName), about \(model.downloadMB) megabytes")
        case .downloading:
            Button("Stop") { downloader.cancel(model) }.pillButton(prominent: false)
        case .installed:
            Menu {
                Button("Remove from this iPhone", systemImage: "trash", role: .destructive) { downloader.remove(model) }
            } label: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.title3)
                    .frame(minWidth: Theme.minTap, minHeight: Theme.minTap, alignment: .trailing)
            }
            .accessibilityLabel("Downloaded. Options")
        case .failed:
            Button("Retry") { downloader.download(model) }.pillButton()
        }
    }
}

extension LocalModelDownloader {
    func isInstalled(_ model: LocalModel) -> Bool {
        if case .installed = status[model] ?? .missing { return true }
        return false
    }

    /// The app's downloader: the shared store, with one line in the app's log per download or removal. Whisper's
    /// files (taken out 2026-12-15, ~220 MB) are deleted here, the first time the app opens after that.
    @MainActor
    static func forApp() -> LocalModelDownloader {
        let root = LocalModelStore.shared()?.root
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Models", isDirectory: true)
        let store = LocalModelStore(root: root)
        let retired = store.removeRetired()
        let downloader = LocalModelDownloader(store: store)
        downloader.onLine = { line in _ = EventLog.appGroup(LogFiles.app)?.append(line) }
        switch retired {
        case .removed(let megabytes)?:
            downloader.onLine?("Model removed: whisper-small (taken out of the keyboard) · \(megabytes) MB freed")
        case .notRemoved(let megabytes)?:
            downloader.onLine?("Model whisper-small not removed (\(megabytes) MB): tried again at the next open")
        case nil:
            break
        }
        return downloader
    }
}

private extension LocalModel {
    var shortName: String {
        switch self {
        case .parakeetUltra: return "Parakeet"
        }
    }

    var note: String {
        switch self {
        case .parakeetUltra: return "Spanish and English, even mixed. Also ElevenLabs+'s backup with no internet."
        }
    }
}

import Foundation

/// Holds one offline model in the keyboard (build 12). Both real models (LocalSpeech) and the tests' pretend
/// model are built on it, so the Mac tests cover the real rules:
/// - Every dictation and every first load holds a *use* of the model, from before its load to after its last
///   call. Letting the model go (the emoji panel, low memory, another engine picked) while a use is held
///   waits until the last use ends, so a model is never pulled out from under a dictation that loads or
///   writes with it. (The review of 2026-12-07 found a cancelled dictation could do that to the next one.)
/// - One load at a time: a second caller waits for the load already running, never starts its own (two at
///   once would double the memory). A let-go asked during a load happens when the load ends.
/// - One transcription at a time (`oneAtATime`), so two dictations never write with one model at once.
/// - A model not kept loaded goes when its last use ends.
@MainActor
open class LoadingModel<Loaded> {
    public private(set) var loaded: Loaded?
    private var loading: Task<Loaded, Error>?
    private var uses = 0
    private var letGoWhenFree = false
    private var lastWork: Task<Void, Never>?

    /// True: stays loaded between dictations. False: let go when its last use ends.
    public let keepsLoaded: Bool

    public init(keepsLoaded: Bool) {
        self.keepsLoaded = keepsLoaded
    }

    public var isLoaded: Bool { loaded != nil }
    public var isLoading: Bool { loading != nil }
    public var inUse: Bool { uses > 0 }

    /// A dictation or a first load starts using the model. A let-go asked before is dropped: the newest
    /// wish wins, and memory is checked again before any load.
    public func beginUse() {
        uses += 1
        letGoWhenFree = false
    }

    /// The use started by `beginUse` ended.
    public func endUse() {
        guard uses > 0 else { return }
        uses -= 1
        if uses == 0, letGoWhenFree || !keepsLoaded { letGo() }
    }

    /// Lets the model go: now when nobody uses it and no load is running, otherwise as soon as that ends.
    public func unload() {
        if uses > 0 || loading != nil {
            letGoWhenFree = true
        } else {
            letGo()
        }
    }

    private func letGo() {
        guard loading == nil else {
            letGoWhenFree = true
            return
        }
        letGoWhenFree = false
        guard let old = loaded else { return }
        loaded = nil
        release(old)
    }

    /// Loads with `make` (run off the main thread) unless it's loaded or loading already.
    public func load(_ make: @escaping @Sendable () async throws -> Loaded) async throws -> Loaded {
        if let loaded { return loaded }
        if let loading { return try await loading.value }
        // The load's own task records the model before anyone waiting on it goes on, so every caller finds
        // `loaded` set when its await returns.
        let task = Task { @MainActor () throws -> Loaded in
            defer { self.loading = nil }
            let value = try await Task.detached(priority: .userInitiated) { try await make() }.value
            self.loaded = value
            return value
        }
        loading = task
        let value = try await task.value
        if uses == 0, letGoWhenFree { letGo() }
        return value
    }

    /// Runs `work` (off the main thread) after the transcription before it has ended.
    public func oneAtATime<T>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = lastWork
        let task = Task.detached(priority: .userInitiated) { () async throws -> T in
            await previous?.value
            return try await work()
        }
        lastWork = Task.detached { _ = try? await task.value }
        return try await task.value
    }

    /// Frees a model's memory. Overridden by each model.
    open func release(_ model: Loaded) {}
}

/// Beta 43: what the app's first screen says about the engine picked: it can write at the next tap (and with what, while its key
/// is missing), or why not. The keyboard decides for itself (`KeyboardViewController`); this says the same, for the app.
public enum EngineStatus: Equatable {
    case ready(String?)
    case waiting(String)

    /// Parakeet as the keyboard finds it. `unprepared`: downloaded, but the keyboard never loaded it on this version or iOS, and
    /// it refuses to do that in the middle of a dictation (`localFirstLoad`).
    public enum Parakeet: CaseIterable {
        case missing, unprepared, ready
    }

    /// The first load starts when the keyboard opens. On a real iPhone it took 8 to 125 seconds, and now and then 3 to 6 minutes,
    /// most likely with the keyboard put away meanwhile: iOS may stop it then until it's opened again.
    static let unprepared = "Open the keyboard and keep it open. Parakeet needs up to two minutes."

    /// `needsKey`: the engine dictates in the cloud and its key isn't saved. `appleReady`: Apple's models are on the iPhone and
    /// allowed, so they write instead.
    public static func of(_ engine: DictationChoice, needsKey: Bool, parakeet: Parakeet, appleReady: Bool) -> EngineStatus {
        if engine == .parakeet {
            switch parakeet {
            case .missing: return .waiting("Parakeet isn't on this iPhone yet.")
            case .unprepared: return .waiting(unprepared)
            case .ready: return .ready(nil)
            }
        }
        guard needsKey else { return .ready(nil) }
        // Gemini and Transcribe Live have no stand-in.
        if engine.usesGeminiKey { return .waiting("It needs your Gemini key.") }
        if engine == .auto, parakeet == .ready { return .ready("With Parakeet: no key yet.") }
        if appleReady { return .ready("With Apple's speech: no key yet.") }
        return .waiting(engine == .auto && parakeet == .unprepared ? unprepared : "It needs your ElevenLabs key.")
    }
}

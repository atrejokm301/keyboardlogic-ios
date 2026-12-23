import SwiftUI
import SpikeKit

@main
struct MicTestApp: App {
    @StateObject private var session = AppMicSession()

    var body: some Scene {
        WindowGroup {
            // The links the keyboard opens are handled in RootView (it also picks the tab).
            RootView(session: session)
        }
    }
}

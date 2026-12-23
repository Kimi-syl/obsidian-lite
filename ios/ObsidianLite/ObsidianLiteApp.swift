import SwiftUI

/// Obsidian Lite for iOS — Markdown notes that link themselves, plus
/// tap-to-explain from a local GGUF model. No server, no account.
///
/// Deployment target is iOS 17.0 (see the Xcode project); nothing here uses
/// APIs newer than that.
@main
struct ObsidianLiteApp: App {
    @StateObject private var store = NoteStore()
    @StateObject private var engine = LlamaEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(engine)
        }
    }
}

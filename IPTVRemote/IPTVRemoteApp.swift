import SwiftUI
import XtreamKit

@main
struct IPTVRemoteApp: App {
    @StateObject private var app = AppState()

    init() {
        XtreamPlayer.activateAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
        }
    }
}

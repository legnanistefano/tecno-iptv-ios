import SwiftUI
import XtreamKit

@main
struct IPTVRemoteApp: App {
    @StateObject private var app = AppState()
    // Gestore download offline condiviso (vive quanto l'app, anche ai risvegli in background).
    @StateObject private var downloads = DownloadManager.shared
    // Aggancia l'AppDelegate: riceve il completion handler dei download in background.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        XtreamPlayer.activateAudioSession()
        // Cache più ampia per loghi e locandine (scorrere le liste non le riscarica).
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(downloads)
                .preferredColorScheme(.dark)
        }
    }
}

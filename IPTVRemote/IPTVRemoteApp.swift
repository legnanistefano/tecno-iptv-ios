import SwiftUI
import XtreamKit

@main
struct IPTVRemoteApp: App {
    @StateObject private var app = AppState()
    // Gestore download offline condiviso (vive quanto l'app, anche ai risvegli in background).
    @StateObject private var downloads = DownloadManager.shared
    // Aggancia l'AppDelegate: riceve il completion handler dei download in background.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // Controllo VPN (stato rilevato + impostazioni). Condiviso: lo usano anche player e barra in alto.
    @StateObject private var vpn = VPNMonitor.shared
    @Environment(\.scenePhase) private var scenePhase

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
                .environmentObject(vpn)
                .preferredColorScheme(.dark)
                // Telecomando su Apple Watch (WatchConnectivity): manda preferiti/recenti
                // e stato, riceve i comandi. Nessun effetto se non c'è un Watch abbinato.
                .onAppear { WatchBridge.shared.start(app: app) }
                // >>> onda5-mini
                // Logout o cambio account: il mini-lettore si ferma.
                .onChange(of: app.phase) { p in
                    if p != .loggedIn {
                        MiniPlayerCenter.shared.stop()
                        PlatformStore.shared.reset()
                    }
                }
                .onChange(of: app.listScope) { _ in MiniPlayerCenter.shared.stop() }
                // <<< onda5-mini
                // >>> onda5-system: widget "Ora in onda" (App Group) e pulsanti del Centro di Controllo.
                .onAppear {
                    LiveActivityManager.shared.endOrphans()     // onda5-fix: attività di un avvio precedente
                    WidgetSnapshotService.shared.start(app: app)
                    let state = app
                    TecnoLinkBridge.handler = { url in _ = DeepLinkRouter.handle(url, app: state) }
                }
                // <<< onda5-system
                // tecno://vpn: ritorno dal Comando Rapido "Attiva VPN" → ricontrolla la VPN.
                // Gli altri link tecno:// (widget, Siri, Comandi Rapidi): canali, schede,
                // guida e ricerca (vedi DeepLinkRouter).
                .onOpenURL { url in
                    if vpn.handleOpenURL(url) { return }
                    DeepLinkRouter.handle(url, app: app)
                }
        }
        // Tornando nell'app (es. da OpenVPN Connect) ricontrolla se la VPN è attiva.
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                vpn.refreshSoon()
                // L'app resta sospesa anche per giorni: guida (limite di 6 h già dentro
                // ensureEPG) e liste scadute si aggiornano al ritorno.
                if app.phase == .loggedIn {
                    app.ensureEPG()
                    app.refreshStaleLoaded()
                }
            }
            // >>> onda5-system: all'uscita aggiorna i programmi per i widget.
            if phase == .background { WidgetSnapshotService.shared.writeNow() }
            // <<< onda5-system
        }
    }
}

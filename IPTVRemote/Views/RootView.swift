import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        switch app.phase {
        case .loggedIn:
            MainTabView()
                .alert("Accesso non riuscito", isPresented: Binding(
                    get: { app.loginError != nil },
                    set: { if !$0 { app.loginError = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text((app.loginError ?? "") + "\nResti collegato all'account di prima.")
                }
        case .loggingIn where app.account != nil:
            VStack(spacing: 16) {
                ProgressView()
                Text("Connessione…").foregroundStyle(.secondary)
            }
        default:
            LoginView()
        }
    }
}

/// Schede in basso (la selezione serve ad aprire Live TV dal tocco su un promemoria).
enum MainTab: Hashable {
    case home, live, movies, series, search
}

struct MainTabView: View {
    @EnvironmentObject var app: AppState
    /// "home" oppure "live" (Impostazioni → Home).
    @AppStorage("home.start") private var start = "home"
    @State private var tab: MainTab?
    @State private var showDownloads = false
    @ObservedObject private var platforms = PlatformStore.shared
    @Environment(\.accessibilityReduceMotion) private var calm
    // >>> onda5-mini
    @ObservedObject private var mini = MiniPlayerCenter.shared
    // <<< onda5-mini

    var body: some View {
        // 5 schede (oltre la 5ª iOS le nasconderebbe in "Altro").
        // Le Impostazioni si aprono dall'ingranaggio in alto a sinistra, i Download dalla Home.
        TabView(selection: selection) {
            HomeView(mini: mini, openDownloads: { showDownloads = true })
                .miniPlayerInset(mini)
                .tabItem { Label("Home", systemImage: "house") }
                .tag(MainTab.home)
            LiveTVView()
                .miniPlayerInset(mini)     // onda5-mini
                .tabItem { Label("Live TV", systemImage: "tv") }
                .tag(MainTab.live)
            MoviesView()
                .miniPlayerInset(mini)     // onda5-mini
                .tabItem { Label("Film", systemImage: "film") }
                .tag(MainTab.movies)
            SeriesView()
                .miniPlayerInset(mini)     // onda5-mini
                .tabItem { Label("Serie", systemImage: "rectangle.stack") }
                .tag(MainTab.series)
            SearchView()
                .miniPlayerInset(mini)     // onda5-mini
                .tabItem { Label("Cerca", systemImage: "magnifyingglass") }
                .tag(MainTab.search)
        }
        .sheet(isPresented: $showDownloads) {
            DownloadsView().environmentObject(app).environmentObject(DownloadManager.shared)
                .presentationDragIndicator(.visible)
        }
        // La piattaforma aperta copre le schede di Tecno (e la loro barra), non il mini-lettore.
        .overlay {
            ZStack {
                if let id = platforms.open {
                    PlatformHost(id: id, mini: mini)
                        .transition(zoom)
                }
            }
        }
        // >>> onda5-mini
        // Mini-lettore sopra la barra delle schede; tocco = di nuovo a schermo intero.
        .overlay(alignment: .bottom) { MiniPlayerOverlay(center: mini, lift: miniLift) }
        .fullScreenCover(item: $mini.restoring) { s in
            MiniPlayerOverlay.restoredPlayer(s)
                .environmentObject(app)
        }
        // <<< onda5-mini
        // Tocco su un promemoria (anche ad app chiusa: il valore resta in attesa
        // finché questa vista non compare): vai su Live TV e apri il canale.
        .onReceive(ReminderManager.shared.$tappedStreamID) { id in
            guard let id else { return }
            let scope = ReminderManager.shared.tappedScope
            ReminderManager.shared.tappedScope = nil
            // @Published avvisa prima di salvare il nuovo valore: azzerarlo qui dentro
            // verrebbe sovrascritto e il canale si riaprirebbe alla prossima ricostruzione
            // della vista (es. cambio account). Lo si azzera subito dopo, fuori dalla notifica.
            Task { @MainActor in
                if ReminderManager.shared.tappedStreamID == id {
                    ReminderManager.shared.tappedStreamID = nil
                }
            }
            // Promemoria di un altro account: non aprire un canale a caso di quello attivo.
            guard scope == app.listScope else { return }
            // Il canale del promemoria è già a schermo intero: resta com'è.
            guard id != app.playingLiveStreamID else { return }
            leaveOverlays()
            tab = .live
            app.pendingLiveStreamID = id
        }
        // onReceive e non onChange: il canale può essere già in attesa (widget o Siri ad app chiusa).
        .onReceive(app.$pendingLiveStreamID) { id in
            if id != nil { leaveOverlays(); tab = .live }
        }
        // Link tecno://tab/… (widget, Siri, Comandi Rapidi). Anche ad app appena aperta:
        // onReceive riceve subito il valore in attesa. Come sopra, si azzera dopo la notifica.
        .onReceive(app.$pendingTab) { name in
            guard let name else { return }
            Task { @MainActor in
                if app.pendingTab == name { app.pendingTab = nil }
            }
            leaveOverlays()
            switch name {
            case "home": tab = .home
            case "film": tab = .movies
            case "serie": tab = .series
            case "cerca": tab = .search
            case "download":
                tab = .home
                // Dopo l'eventuale chiusura di un altro foglio.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    showDownloads = true
                }
            case "guida":
                tab = .live
                app.pendingOpenGuide = true     // la apre LiveTVView
            default: tab = .live
            }
        }
        // Ricerca da Siri / tecno://cerca?q=…: il testo lo prende SearchView.
        .onReceive(app.$pendingSearch) { q in
            if q != nil { leaveOverlays(); tab = .search }
        }
        // Video ridotto partendo dai Download: il foglio coprirebbe il mini-lettore.
        .onChange(of: mini.isActive) { on in if on { showDownloads = false } }
        // La scheda iniziale si fissa qui: cambiarla nelle Impostazioni vale dal prossimo avvio.
        .onAppear { if tab == nil { tab = firstTab } }
    }

    private var firstTab: MainTab { start == "live" ? .live : .home }
    private var selection: Binding<MainTab> { Binding(get: { tab ?? firstTab }, set: { tab = $0 }) }
    /// La piattaforma si apre ingrandendosi dal punto toccato.
    private var zoom: AnyTransition {
        if calm { return AnyTransition.opacity }
        return AnyTransition.scale(scale: 0.12, anchor: platforms.openFrom).combined(with: AnyTransition.opacity)
    }
    private var miniLift: CGFloat {
        guard let id = platforms.open else { return 55 }
        return (platforms.session.flatMap { $0.id == id ? $0.look : nil } ?? id.app).barHeight + 6
    }

    /// Una scheda di Tecno deve vedersi: via la piattaforma aperta e il foglio dei download.
    private func leaveOverlays() {
        platforms.close()
        showDownloads = false
    }
}

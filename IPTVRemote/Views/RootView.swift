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
    case live, movies, series, search, downloads
}

struct MainTabView: View {
    @EnvironmentObject var app: AppState
    @State private var tab: MainTab = .live

    var body: some View {
        // 5 schede (oltre la 5ª iOS le nasconderebbe in "Altro").
        // Le Impostazioni si aprono dall'ingranaggio in alto a sinistra.
        TabView(selection: $tab) {
            LiveTVView()
                .tabItem { Label("Live TV", systemImage: "tv") }
                .tag(MainTab.live)
            MoviesView()
                .tabItem { Label("Film", systemImage: "film") }
                .tag(MainTab.movies)
            SeriesView()
                .tabItem { Label("Serie", systemImage: "rectangle.stack") }
                .tag(MainTab.series)
            SearchView()
                .tabItem { Label("Cerca", systemImage: "magnifyingglass") }
                .tag(MainTab.search)
            DownloadsView()
                .tabItem { Label("Download", systemImage: "arrow.down.circle") }
                .tag(MainTab.downloads)
        }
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
            tab = .live
            app.pendingLiveStreamID = id
        }
        .onChange(of: app.pendingLiveStreamID) { id in
            if id != nil { tab = .live }
        }
    }
}

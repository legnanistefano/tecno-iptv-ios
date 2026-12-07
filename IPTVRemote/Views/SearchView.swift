import SwiftUI
import XtreamKit

struct SearchView: View {
    @EnvironmentObject var app: AppState

    @State private var query = ""
    @State private var live: [XtreamLiveStream] = []
    @State private var movies: [XtreamVODStream] = []
    @State private var series: [XtreamSeries] = []
    @State private var ready = false
    @State private var sheetChannel: XtreamLiveStream?
    @State private var launch: LiveLaunch?
    // >>> onda5-social: anteprima dal vivo tenendo premuto un canale
    @StateObject private var previews = ChannelPreviewCenter()
    @AppStorage(ChannelPreviewPrefs.key) private var previewOnHold = true
    /// Categorie per adulti col controllo genitori attivo: niente anteprima.
    @State private var noPreviewCats: Set<String> = []
    // <<< onda5-social

    private var q: String { query.trimmingCharacters(in: .whitespaces) }
    private var liveHits: [XtreamLiveStream] { q.count < 2 ? [] : live.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(50).map { $0 } }
    private var movieHits: [XtreamVODStream] { q.count < 2 ? [] : movies.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(50).map { $0 } }
    private var seriesHits: [XtreamSeries] { q.count < 2 ? [] : series.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(50).map { $0 } }

    var body: some View {
        NavigationStack {
            Group {
                if !ready {
                    StatusView(message: "Preparo la ricerca…")
                } else if q.count < 2 {
                    StatusView(message: "Scrivi almeno 2 lettere per cercare fra canali, film e serie.")
                } else {
                    List {
                        if !liveHits.isEmpty {
                            Section("Canali") {
                                ForEach(liveHits) { ch in
                                    Button { play(ch) } label: {
                                        HStack(spacing: 10) {
                                            Poster(url: ch.icon, width: 36, height: 36, corner: 6, contentMode: .fit)
                                            Text(ch.name).lineLimit(1)
                                        }
                                    }
                                    // >>> onda5-social: anteprima + voci del menu
                                    .channelPreviewMenu(ch, app: app, center: previews,
                                                        enabled: previewOnHold && !noPreviewCats.contains(ch.categoryId ?? "")) {
                                        Button { play(ch, adopt: true) } label: {
                                            Label("Guarda", systemImage: "play.fill")
                                        }
                                        Button { sheetChannel = ch } label: {
                                            Label("Guida TV", systemImage: "list.bullet.rectangle")
                                        }
                                        favButton("live", ch.streamId, ch.name)
                                    }
                                    // <<< onda5-social
                                }
                            }
                        }
                        if !movieHits.isEmpty {
                            Section("Film") {
                                ForEach(movieHits) { m in
                                    NavigationLink { MovieDetailView(movie: m) } label: {
                                        Label(m.name, systemImage: "film").lineLimit(1)
                                    }
                                }
                            }
                        }
                        if !seriesHits.isEmpty {
                            Section("Serie") {
                                ForEach(seriesHits) { s in
                                    NavigationLink { SeriesDetailView(series: s) } label: {
                                        Label(s.name, systemImage: "rectangle.stack").lineLimit(1)
                                    }
                                }
                            }
                        }
                        if liveHits.isEmpty && movieHits.isEmpty && seriesHits.isEmpty {
                            Text("Nessun risultato.").foregroundStyle(.secondary)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Cerca")
            .searchable(text: $query, prompt: "Canali, film, serie")
            .settingsToolbar()
        }
        .task { await prepare() }
        // "Cerca in Tecno" (Siri) e tecno://cerca?q=…: scrive il testo nella ricerca.
        .onReceive(app.$pendingSearch) { text in
            guard let text else { return }
            Task { @MainActor in
                if app.pendingSearch == text { app.pendingSearch = nil }
            }
            query = text
        }
        .onChange(of: app.catalogUpdated) { _ in
            guard ready else { return }
            Task { await prepare(force: true) }
        }
        .onChange(of: app.adultUnlocked) { _ in ready = false; Task { await prepare() } }
        .onChange(of: app.parentalEnabled) { _ in ready = false; Task { await prepare() } }
        // Categorie nascoste a mano da "Gestisci categorie": i loro contenuti escono dai risultati.
        .onChange(of: app.userHiddenCats) { _ in ready = false; Task { await prepare() } }
        .sheet(item: $sheetChannel) { ch in ChannelSheet(channel: ch) }
        .fullScreenCover(item: $launch) { l in
            PlayerView(url: l.url, title: l.channels[l.index].name, live: true,
                       channels: l.channels, channelIndex: l.index,
                       adoptedPlayer: l.player)      // onda5-social: lettore dell'anteprima
        }
    }

    private func play(_ ch: XtreamLiveStream, adopt: Bool = false) {
        let list = liveHits
        guard let i = list.firstIndex(where: { $0.id == ch.id }),
              let url = app.client?.playbackURL(live: ch) else { return }
        app.noteRecentChannel(ch.streamId)
        // onda5-social: "Guarda" dal menu con anteprima continua il flusso dell'anteprima.
        // >>> onda5-fix
        // Sempre: anche un tocco normale riprende il lettore dell'anteprima ancora vivo;
        // altrimenti le anteprime si chiudono subito (un flusso alla volta).
        let lent = previews.claim(streamId: ch.streamId, url: url)
        if lent == nil { previews.stopAll() }
        // <<< onda5-fix
        launch = LiveLaunch(url: url, channels: list, index: i, player: lent)
    }

    private func prepare(force: Bool = false) async {
        guard force || !ready else { return }
        // Usa le cache già caricate dalle altre schede (o le popola ora).
        // Con il controllo genitori attivo, le categorie per adulti non compaiono nei risultati;
        // lo stesso per le categorie nascoste a mano.
        if let l = try? await app.live() {
            let h = app.excludedCategoryIDs(l.cats, kind: .live); live = l.items.filter { !h.contains($0.categoryId ?? "") }
            // onda5-social: niente anteprima per le categorie per adulti col controllo genitori attivo.
            noPreviewCats = app.parentalEnabled ? Set(l.cats.filter { app.isAdultCategory($0) }.map { $0.id }) : []
        }
        if let m = try? await app.vod() {
            let h = app.excludedCategoryIDs(m.cats, kind: .vod); movies = m.items.filter { !h.contains($0.categoryId ?? "") }
        }
        if let s = try? await app.seriesCatalog() {
            let h = app.excludedCategoryIDs(s.cats, kind: .series); series = s.items.filter { !h.contains($0.categoryId ?? "") }
        }
        ready = true
    }
}

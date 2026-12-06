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
                                    .contextMenu {
                                        Button { sheetChannel = ch } label: {
                                            Label("Guida TV", systemImage: "list.bullet.rectangle")
                                        }
                                    }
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
                       channels: l.channels, channelIndex: l.index)
        }
    }

    private func play(_ ch: XtreamLiveStream) {
        let list = liveHits
        guard let i = list.firstIndex(where: { $0.id == ch.id }),
              let url = app.client?.playbackURL(live: ch) else { return }
        app.noteRecentChannel(ch.streamId)
        launch = LiveLaunch(url: url, channels: list, index: i)
    }

    private func prepare(force: Bool = false) async {
        guard force || !ready else { return }
        // Usa le cache già caricate dalle altre schede (o le popola ora).
        // Con il controllo genitori attivo, le categorie per adulti non compaiono nei risultati;
        // lo stesso per le categorie nascoste a mano.
        if let l = try? await app.live() {
            let h = app.excludedCategoryIDs(l.cats, kind: .live); live = l.items.filter { !h.contains($0.categoryId ?? "") }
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

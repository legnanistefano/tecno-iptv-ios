import SwiftUI
import XtreamKit

struct MoviesView: View {
    @EnvironmentObject var app: AppState

    @State private var cats: [XtreamCategory] = []
    @State private var items: [XtreamVODStream] = []
    @State private var selectedCat: String?
    @State private var search = ""
    @State private var onlyFav = false
    @State private var state: LoadState<Void> = .idle
    @State private var showCategoryManager = false

    private let colsGrid = [GridItem(.adaptive(minimum: 110), spacing: 12)]

    @AppStorage("sortVOD") private var sort = 0

    /// Categorie escluse: controllo genitori + nascoste a mano.
    private var hidden: Set<String> { app.excludedCategoryIDs(cats, kind: .vod) }
    private var visibleCats: [XtreamCategory] {
        let h = hidden
        return app.orderedCategories(cats, kind: .vod).filter { !h.contains($0.id) }
    }

    private var filtered: [XtreamVODStream] {
        let h = hidden
        let list = items.filter { m in
            !h.contains(m.categoryId ?? "") &&
            (selectedCat == nil || m.categoryId == selectedCat) &&
            (!onlyFav || app.isFavorite("movie", m.streamId)) &&
            (search.isEmpty || m.name.localizedCaseInsensitiveContains(search))
        }
        switch sort {
        case 1: return CatalogSort.byName(list) { $0.name }
        case 2: return CatalogSort.byRecent(list) { $0.streamId }
        case 3: return CatalogSort.byRating(list) { $0.rating }
        default: return list
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico i film…", loading: true)
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load(force: true) } }
                case .loaded:
                    // Filtro e ordinamento calcolati una volta per aggiornamento della vista.
                    let list = filtered
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: visibleCats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        CatalogStatusLine(kind: .vod, count: list.count, noun: "film")
                        ScrollView {
                          VStack(spacing: 0) {   // niente spazio extra quando la fila è vuota
                            if selectedCat == nil && search.isEmpty && !onlyFav {
                                ContinueWatchingRail(kind: "movie")
                            }
                            LazyVGrid(columns: colsGrid, spacing: 14) {
                                ForEach(list) { m in
                                    NavigationLink { MovieDetailView(movie: m) } label: {
                                        PosterCard(title: m.name, image: m.icon)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { FavMenuButton(kind: "movie", id: m.streamId) }
                                }
                            }
                            .padding(.horizontal)
                          }
                        }
                        .refreshable { await load(force: true) }
                        .overlay {
                            if list.isEmpty {
                                StatusView(message: onlyFav
                                           ? "Nessun preferito qui.\nTieni premuto un film e scegli «Aggiungi ai preferiti»."
                                           : (search.isEmpty ? "Nessun film in questa categoria." : "Nessun risultato per «\(search)»."))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Film")
            .searchable(text: $search, prompt: "Cerca un film")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showCategoryManager = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Gestisci categorie")
                    SortMenu(selection: $sort, options: ["Predefinito", "Nome (A-Z)", "Aggiunti di recente", "Voto"])
                    RefreshButton(kind: .vod) { await load(force: true) }
                }
            }
            .settingsToolbar()
        }
        .task { if case .idle = state { await load() } }
        // "Aggiorna adesso" dalle Impostazioni o da un'altra scheda: mostra la lista nuova.
        .onChange(of: app.catalogUpdated[.vod]) { _ in
            if case .loaded = state { Task { await load() } }
        }
        .onChange(of: hidden) { h in if let c = selectedCat, h.contains(c) { selectedCat = nil } }
        .sheet(isPresented: $showCategoryManager) {
            CategoryManagerView(kind: .vod, categories: cats)
                .environmentObject(app)
        }
    }

    /// Prima la copia salvata (subito), poi, se è vecchia, l'aggiornamento dal server.
    private func load(force: Bool = false) async {
        if items.isEmpty { state = .loading }
        do {
            let r = try await app.vod(force: force)
            cats = r.cats; items = r.items
            state = .loaded(())
            if !force && app.isStale(.vod), let n = try? await app.vod(force: true) {
                cats = n.cats; items = n.items
            }
        } catch {
            if items.isEmpty { state = .failed(errorText(error)) }
        }
    }
}

// Card locandina riutilizzabile: riempie la colonna della griglia e riserva
// due righe al titolo, così le locandine restano allineate in alto e i nomi
// lunghi non vengono troncati mentre resta spazio vuoto a lato.
struct PosterCard: View {
    let title: String
    let image: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: ImageSizing.url(image, tmdb: "w342")) { phase in
                switch phase {
                case .success(let img): img.resizable().interpolation(.high).scaledToFill()
                default:
                    Color.secondary.opacity(0.15)
                        .overlay(Image(systemName: "film").foregroundStyle(.secondary))
                }
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            Text(title).font(.caption).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

// Dettaglio film: testata con sfondo, metadati, Play con ripresa visione,
// trailer, trama espandibile, regia e cast.
struct MovieDetailView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    let movie: XtreamVODStream

    @State private var info: XtreamVODInfo?
    @State private var loading = true
    @State private var playURL: URL?

    private var resumeKey: String { "movie:\(movie.streamId)" }
    private var download: DownloadItem? { downloads.item(id: resumeKey) }

    /// "2023 · 1 h 52 min · Azione, Thriller · ★ 7.4" (voto della lista se la scheda non c'è).
    private var metaText: String {
        let d = info?.details
        return DetailFormat.meta(year: d?.year, durationSecs: d?.durationSecs, genre: d?.genre,
                                 rating: d?.rating ?? DetailFormat.rating(movie.rating))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DetailHero(title: movie.name,
                           backdrop: info?.backdrops.first,
                           poster: info?.cover ?? movie.icon,
                           meta: metaText)

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button { play() } label: {
                            Label(app.resumePosition(resumeKey) > 5 ? "Riprendi" : "Guarda",
                                  systemImage: "play.fill")
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        if let t = info?.details?.trailerURL { TrailerButton(url: t) }

                        downloadButton

                        Button { app.toggleFavorite("movie", movie.streamId) } label: {
                            Image(systemName: app.isFavorite("movie", movie.streamId) ? "star.fill" : "star")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(app.isFavorite("movie", movie.streamId) ? "Togli dai preferiti" : "Aggiungi ai preferiti")
                    }
                    .controlSize(.large)

                    if let d = download, d.state == .downloading || d.state == .paused {
                        ProgressView(value: max(0, min(d.fractionCompleted, 1))) {
                            Text(d.state == .paused ? "Download in pausa · \(Int(d.fractionCompleted * 100))%"
                                                    : "Scaricando… \(Int(d.fractionCompleted * 100))%")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let d = download, d.state == .failed {
                        Text(d.errorMessage ?? "Download non riuscito")
                            .font(.caption).foregroundStyle(.orange)
                    } else if download?.state == .completed {
                        Label("Disponibile offline", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }

                    if app.resumePosition(resumeKey) > 5 {
                        Text("Ripresa da \(timeLabel(app.resumePosition(resumeKey)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    DetailInfoBlock(plot: info?.plot,
                                    director: info?.director,
                                    cast: info?.cast,
                                    country: info?.details?.country,
                                    loading: loading)
                }
                .padding(.horizontal)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle(movie.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if info == nil { await loadInfo() } }
        .fullScreenCover(item: $playURL) { url in
            PlayerView(url: url, title: movie.name, live: false, resumeKey: resumeKey)
        }
    }

    private func timeLabel(_ s: Double) -> String {
        let t = Int(s); return String(format: "%d:%02d", t / 60, t % 60)
    }

    private func play() {
        let ext = info?.containerExtension ?? movie.containerExtension
        app.noteWatching(resumeKey, title: movie.name, poster: info?.cover ?? movie.icon, kind: "movie", ext: ext)
        // >>> onda5-player: dati per i sottotitoli online (OpenSubtitles)
        let cleaned = OpenSubtitlesService.cleanTitle(movie.name)
        let tmdb = info?.details?.tmdbId.flatMap { ($0.isEmpty || $0 == "0") ? nil : $0 }
        SubtitleContextStore.shared.set(
            SubtitleSearchContext(title: cleaned.title, year: info?.details?.year ?? cleaned.year, tmdbId: tmdb),
            for: resumeKey)
        // <<< onda5-player
        // Se è stato scaricato, riproduci il FILE LOCALE (niente rete).
        if let local = downloads.localURL(for: resumeKey) { playURL = local; return }
        guard let url = app.client?.movieURL(streamId: movie.streamId, ext: ext) else { return }
        playURL = url
    }

    // Pulsante Scarica/stato: cambia aspetto in base allo stato del download.
    @ViewBuilder private var downloadButton: some View {
        switch download?.state {
        case .downloading:
            Button { downloads.pause(id: resumeKey) } label: { Image(systemName: "pause.fill") }
                .buttonStyle(.bordered)
                .accessibilityLabel("Metti in pausa il download")
        case .queued:
            // In coda dietro altri download: l'orologio lo segnala, il tocco lo mette in pausa.
            Button { downloads.pause(id: resumeKey) } label: { Image(systemName: "clock") }
                .buttonStyle(.bordered)
                .accessibilityLabel("In coda, tocca per mettere in pausa")
        case .paused, .failed:
            Button { downloads.resume(id: resumeKey) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.bordered)
                .accessibilityLabel("Riprendi il download")
        case .completed:
            Button(role: .destructive) { downloads.remove(id: resumeKey) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Elimina il download")
        default:   // nil
            Button { startDownload() } label: { Image(systemName: "arrow.down.circle") }
                .buttonStyle(.bordered)
                .accessibilityLabel("Scarica")
        }
    }

    private func startDownload() {
        let ext = info?.containerExtension ?? movie.containerExtension
        guard let url = app.client?.movieURL(streamId: movie.streamId, ext: ext) else { return }
        downloads.setServerConnectionLimit(app.userInfo?.maxConnections)   // niente 2 download con 1 connessione
        downloads.start(id: resumeKey, title: movie.name,
                        poster: info?.cover ?? movie.icon, remoteURL: url, ext: ext)
    }

    private func loadInfo() async {
        loading = true
        defer { loading = false }
        guard let c = app.client else { return }
        info = try? await c.vodInfo(streamId: movie.streamId)
    }
}

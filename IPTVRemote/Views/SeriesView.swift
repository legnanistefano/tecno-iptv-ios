import SwiftUI
import XtreamKit

struct SeriesView: View {
    @EnvironmentObject var app: AppState

    @State private var cats: [XtreamCategory] = []
    @State private var items: [XtreamSeries] = []
    @State private var selectedCat: String?
    @State private var search = ""
    @State private var onlyFav = false
    @State private var state: LoadState<Void> = .idle
    @State private var showCategoryManager = false

    private let colsGrid = [GridItem(.adaptive(minimum: 110), spacing: 12)]

    @AppStorage("sortSeries") private var sort = 0

    /// Categorie escluse: controllo genitori + nascoste a mano.
    private var hidden: Set<String> { app.excludedCategoryIDs(cats, kind: .series) }
    private var visibleCats: [XtreamCategory] {
        let h = hidden
        return app.orderedCategories(cats, kind: .series).filter { !h.contains($0.id) }
    }

    private var filtered: [XtreamSeries] {
        let h = hidden
        let list = items.filter { s in
            !h.contains(s.categoryId ?? "") &&
            (selectedCat == nil || s.categoryId == selectedCat) &&
            (!onlyFav || app.isFavorite("series", s.seriesId)) &&
            (search.isEmpty || s.name.localizedCaseInsensitiveContains(search))
        }
        switch sort {
        case 1: return CatalogSort.byName(list) { $0.name }
        case 2: return CatalogSort.byRecent(list) { $0.seriesId }
        case 3: return CatalogSort.byRating(list) { $0.rating }
        default: return list
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico le serie…", loading: true)
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load(force: true) } }
                case .loaded:
                    // Filtro e ordinamento calcolati una volta per aggiornamento della vista.
                    let list = filtered
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: visibleCats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        CatalogStatusLine(kind: .series, count: list.count, noun: "serie")
                        ScrollView {
                          VStack(spacing: 0) {   // niente spazio extra quando la fila è vuota
                            if selectedCat == nil && search.isEmpty && !onlyFav {
                                ContinueWatchingRail(kind: "ep")
                            }
                            LazyVGrid(columns: colsGrid, spacing: 14) {
                                ForEach(list) { s in
                                    NavigationLink { SeriesDetailView(series: s) } label: {
                                        PosterCard(title: s.name, image: s.cover)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { FavMenuButton(kind: "series", id: s.seriesId) }
                                }
                            }
                            .padding(.horizontal)
                          }
                        }
                        .refreshable { await load(force: true) }
                        .overlay {
                            if list.isEmpty && !app.isM3U {
                                StatusView(message: onlyFav
                                           ? "Nessun preferito qui.\nTieni premuto una serie e scegli «Aggiungi ai preferiti»."
                                           : (search.isEmpty ? "Nessuna serie in questa categoria." : "Nessun risultato per «\(search)»."))
                            }
                        }
                    }
                }
            }
            .overlay {
                // Le liste M3U non hanno stagioni ed episodi: le serie sono fra i Film.
                if app.isM3U {
                    StatusView(message: "Con le liste M3U le serie si trovano in Film")
                        .background(Color(.systemBackground))
                }
            }
            .navigationTitle("Serie")
            .searchable(text: $search, prompt: "Cerca una serie")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showCategoryManager = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Gestisci categorie")
                    SortMenu(selection: $sort, options: ["Predefinito", "Nome (A-Z)", "Aggiunti di recente", "Voto"])
                    RefreshButton(kind: .series) { await load(force: true) }
                }
            }
            .settingsToolbar()
        }
        .task { if case .idle = state { await load() } }
        // "Aggiorna adesso" dalle Impostazioni o da un'altra scheda: mostra la lista nuova.
        .onChange(of: app.catalogUpdated[.series]) { _ in
            if case .loaded = state { Task { await load() } }
        }
        .onChange(of: hidden) { h in if let c = selectedCat, h.contains(c) { selectedCat = nil } }
        .sheet(isPresented: $showCategoryManager) {
            CategoryManagerView(kind: .series, categories: cats)
                .environmentObject(app)
        }
    }

    /// Prima la copia salvata (subito), poi, se è vecchia, l'aggiornamento dal server.
    private func load(force: Bool = false) async {
        if items.isEmpty { state = .loading }
        do {
            let r = try await app.seriesCatalog(force: force)
            cats = r.cats; items = r.items
            state = .loaded(())
            if !force && app.isStale(.series), let n = try? await app.seriesCatalog(force: true) {
                cats = n.cats; items = n.items
            }
        } catch {
            if items.isEmpty { state = .failed(errorText(error)) }
        }
    }
}

struct SeriesDetailView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    let series: XtreamSeries
    /// Scheda della serie (trama, cast, sfondi, trailer) da get_series_info.
    @State private var details: XtreamMediaDetails?

    @State private var episodes: [XtreamEpisode] = []
    @State private var state: LoadState<Void> = .idle
    @State private var episodeLaunch: SeriesEpisodeLaunch?
    // Scarica/annulla stagione: richiesta di conferma e stagione di cui si stima la dimensione.
    @State private var seasonAsk: SeasonDownloadAsk?
    @State private var estimatingSeason: Int?

    private var bySeason: [(season: Int, items: [XtreamEpisode])] {
        let groups = Dictionary(grouping: episodes) { $0.season ?? 0 }
        return groups.keys.sorted().map {
            ($0, (groups[$0] ?? []).sorted { ($0.episodeNum ?? 0) < ($1.episodeNum ?? 0) })
        }
    }

    var body: some View {
        Group {
            switch state {
            case .loading, .idle: StatusView(message: "Carico gli episodi…", loading: true)
            case .failed(let m): StatusView(message: m, isError: true) { Task { await load() } }
            case .loaded:
                List {
                    seriesHeader
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                    if episodes.isEmpty {
                        Text("Nessun episodio disponibile su questo server.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(bySeason, id: \.season) { group in
                        Section {
                            ForEach(group.items) { ep in
                                Button { play(ep) } label: {
                                    HStack {
                                        Text("\(ep.episodeNum ?? 0).")
                                            .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                                        VStack(alignment: .leading) {
                                            Text(ep.title ?? "Episodio \(ep.episodeNum ?? 0)").lineLimit(2)
                                            if app.resumePosition("ep:\(ep.id)") > 5 {
                                                Text("Ripresa disponibile").font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer()
                                        episodeStatus(ep)
                                        Image(systemName: "play.circle").foregroundStyle(Color.accentColor)
                                    }
                                }
                                .swipeActions(edge: .trailing) { episodeSwipe(ep) }
                            }
                        } header: {
                            seasonHeader(group.season, group.items)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .confirmationDialog(seasonAsk?.title ?? "", isPresented: seasonAskShown,
                            titleVisibility: .visible, presenting: seasonAsk) { ask in
            seasonAskActions(ask)
        } message: { ask in
            Text(seasonAskMessage(ask))
        }
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { app.toggleFavorite("series", series.seriesId) } label: {
                    Image(systemName: app.isFavorite("series", series.seriesId) ? "star.fill" : "star")
                }
                .accessibilityLabel(app.isFavorite("series", series.seriesId) ? "Togli dai preferiti" : "Aggiungi ai preferiti")
            }
        }
        .task { if case .idle = state { await load() } }
        .fullScreenCover(item: $episodeLaunch) { l in
            PlayerView(url: l.queue[l.index].url, title: l.queue[l.index].title, live: false,
                       resumeKey: l.queue[l.index].resumeKey,
                       episodes: l.queue, episodeIndex: l.index)
        }
    }

    /// Avvia l'episodio con in coda TUTTI gli episodi della serie (stagione e numero
    /// crescenti): il player passa da solo al successivo.
    private func play(_ ep: XtreamEpisode) {
        let queue = episodeQueue()
        guard let i = queue.firstIndex(where: { $0.id == ep.id }) else { return }
        queue[i].onStart()
        episodeLaunch = SeriesEpisodeLaunch(queue: queue, index: i)
    }

    private func episodeQueue() -> [EpisodeQueueItem] {
        let app = self.app
        let seriesName = series.name
        let poster = series.cover
        // >>> onda5-player: dati per i sottotitoli online (OpenSubtitles)
        let subTitle = OpenSubtitlesService.cleanTitle(seriesName)
        let seriesTmdb = details?.tmdbId.flatMap { ($0.isEmpty || $0 == "0") ? nil : $0 }
        // <<< onda5-player
        return bySeason.flatMap { group -> [EpisodeQueueItem] in
            group.items.compactMap { ep -> EpisodeQueueItem? in
                let key = "ep:\(ep.id)"
                // Se l'episodio è stato scaricato, riproduci il FILE LOCALE.
                guard let url = downloads.localURL(for: key) ?? app.client?.playbackURL(episode: ep) else { return nil }
                let name = ep.title ?? seriesName
                let ext = ep.containerExtension
                // >>> onda5-player
                SubtitleContextStore.shared.set(
                    SubtitleSearchContext(title: subTitle.title, year: subTitle.year,
                                          parentTmdbId: seriesTmdb,
                                          season: ep.season ?? group.season, episode: ep.episodeNum),
                    for: key)
                // <<< onda5-player
                return EpisodeQueueItem(
                    id: ep.id,
                    title: "S\(group.season) E\(ep.episodeNum ?? 0) · \(name)",
                    url: url,
                    resumeKey: key,
                    onStart: {
                        noteForPlatforms(ep)
                        app.noteWatching(key, title: "\(seriesName) · \(name)", poster: poster,
                                         kind: "ep", ext: ext)
                    }
                )
            }
        }
    }

    /// Collega la puntata alla sua serie: "Continua a guardare" e i download delle piattaforme la ritrovano.
    private func noteForPlatforms(_ ep: XtreamEpisode) {
        let all = bySeason.flatMap { $0.items }
        let i = all.firstIndex { $0.id == ep.id }
        let after: XtreamEpisode? = i.flatMap { $0 + 1 < all.count ? all[$0 + 1] : nil }
        func ref(_ e: XtreamEpisode, next: String?) -> EpRef {
            EpRef(seriesID: series.seriesId, seriesName: series.name, season: e.season ?? 0, number: e.episodeNum ?? 0,
                  name: PText.episode(e.title), minutes: e.durationSecs.flatMap { $0 >= 60 ? $0 / 60 : nil }, image: e.image, next: next)
        }
        var list = [(key: "ep:\(ep.id)", ref: ref(ep, next: after.map { "ep:\($0.id)" }))]
        if let after { list.append((key: "ep:\(after.id)", ref: ref(after, next: nil))) }
        PlatformStore.shared.note(list)
    }

    private func startDownload(_ ep: XtreamEpisode) {
        guard let url = app.client?.playbackURL(episode: ep) else { return }
        noteForPlatforms(ep)
        downloads.start(id: "ep:\(ep.id)",
                        title: ep.title ?? "\(series.name) · Ep. \(ep.episodeNum ?? 0)",
                        poster: series.cover, remoteURL: url, ext: ep.containerExtension)
    }

    // Glifo di stato download a destra del titolo episodio.
    @ViewBuilder private func episodeStatus(_ ep: XtreamEpisode) -> some View {
        switch downloads.item(id: "ep:\(ep.id)")?.state {
        case .completed: Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
        case .downloading, .paused, .queued: Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
        case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
        default: EmptyView()
        }
    }

    // Azioni "swipe" per scaricare/mettere in pausa/eliminare l'episodio.
    @ViewBuilder private func episodeSwipe(_ ep: XtreamEpisode) -> some View {
        let key = "ep:\(ep.id)"
        switch downloads.item(id: key)?.state {
        case .completed:
            Button(role: .destructive) { downloads.remove(id: key) } label: { Label("Elimina", systemImage: "trash") }
        case .downloading, .queued:
            Button { downloads.pause(id: key) } label: { Label("Pausa", systemImage: "pause") }.tint(.orange)
        case .paused, .failed:
            Button { downloads.resume(id: key) } label: { Label("Riprendi", systemImage: "arrow.clockwise") }.tint(.blue)
        default:
            Button { startDownload(ep) } label: { Label("Scarica", systemImage: "arrow.down") }.tint(.accentColor)
        }
    }

    private func load() async {
        state = .loading
        do {
            guard let c = app.client else { throw XtreamError.notAuthenticated }
            let info = try await c.seriesInfo(seriesId: series.seriesId)
            episodes = info.allEpisodes
            details = info.details
            state = .loaded(())
        } catch { state = .failed(errorText(error)) }
    }
}

// MARK: - Testata della scheda serie

extension SeriesDetailView {
    /// "2019 · 3 stagioni · 45 min/ep · Dramma · ★ 8.1" (voto della lista se manca la scheda).
    private var metaText: String {
        let n = bySeason.count
        let seasons: [String] = n == 0 ? [] : [n == 1 ? "1 stagione" : "\(n) stagioni"]
        return DetailFormat.meta(year: details?.year, extra: seasons,
                                 durationSecs: details?.durationSecs, perEpisode: true,
                                 genre: details?.genre,
                                 rating: details?.rating ?? DetailFormat.rating(series.rating))
    }

    // Testata della serie: sfondo, locandina, metadati, trailer, trama, regia e cast.
    private var seriesHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            DetailHero(title: series.name,
                       backdrop: details?.backdrops.first,
                       poster: details?.cover ?? series.cover,
                       meta: metaText)
            VStack(alignment: .leading, spacing: 14) {
                if let t = details?.trailerURL { TrailerButton(url: t) }
                DetailInfoBlock(plot: details?.plot ?? series.plot,
                                director: details?.director,
                                cast: details?.cast,
                                country: details?.country,
                                loading: false)
            }
            .padding(.horizontal)
        }
        .padding(.bottom, 8)
    }
}

/// Apertura del player su un episodio, con la coda degli episodi della serie.
private struct SeriesEpisodeLaunch: Identifiable {
    let id = UUID()
    let queue: [EpisodeQueueItem]
    let index: Int
}

// MARK: - Scarica stagione

/// Conferma per scaricare (o annullare) una stagione intera.
private struct SeasonDownloadAsk: Identifiable {
    enum Kind { case download, cancel }
    let kind: Kind
    let season: Int
    let episodes: [XtreamEpisode]   // episodi interessati
    let estimate: Int64?            // byte stimati (solo per lo scaricamento)

    var id: String { (kind == .download ? "d" : "c") + String(season) }
    var title: String {
        kind == .download ? "Scaricare la stagione \(season)?"
                          : "Annullare i download della stagione \(season)?"
    }
}

extension SeriesDetailView {
    /// Episodi ancora da scaricare: mai avviati, in pausa o falliti.
    private func seasonPending(_ eps: [XtreamEpisode]) -> [XtreamEpisode] {
        eps.filter { ep in
            switch downloads.item(id: "ep:\(ep.id)")?.state {
            case .completed, .downloading, .queued: return false
            default: return true
            }
        }
    }

    /// Episodi con un download iniziato e non finito (in coda, in corso, in pausa, fallito).
    private func seasonUnfinished(_ eps: [XtreamEpisode]) -> [XtreamEpisode] {
        eps.filter { ep in
            guard let st = downloads.item(id: "ep:\(ep.id)")?.state else { return false }
            return st != .completed
        }
    }

    /// Almeno un episodio della stagione sta scaricando, aspetta il turno o è in pausa.
    private func seasonBusy(_ eps: [XtreamEpisode]) -> Bool {
        eps.contains { ep in
            let st = downloads.item(id: "ep:\(ep.id)")?.state
            return st == .downloading || st == .queued || st == .paused
        }
    }

    // Testata della stagione: titolo, quanti episodi sono scaricati e menu download.
    @ViewBuilder private func seasonHeader(_ season: Int, _ eps: [XtreamEpisode]) -> some View {
        let done = eps.filter { downloads.isDownloaded("ep:\($0.id)") }.count
        let pending = seasonPending(eps)
        let busy = seasonBusy(eps)
        HStack(spacing: 8) {
            Text("Stagione \(season)")
            if done > 0 || busy {
                Text("\(done)/\(eps.count) scaricati")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if estimatingSeason == season {
                ProgressView().controlSize(.small)
            } else if pending.isEmpty && !busy {
                // Tutta la stagione è già sul telefono.
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Stagione scaricata")
            } else {
                Menu {
                    if !pending.isEmpty {
                        Button { askSeasonDownload(season, pending) } label: {
                            Label(pending.count == 1 ? "Scarica stagione (1 episodio)"
                                                     : "Scarica stagione (\(pending.count) episodi)",
                                  systemImage: "arrow.down.circle")
                        }
                    }
                    if busy {
                        Button(role: .destructive) {
                            seasonAsk = SeasonDownloadAsk(kind: .cancel, season: season,
                                                          episodes: seasonUnfinished(eps), estimate: nil)
                        } label: {
                            Label("Annulla download della stagione", systemImage: "xmark.circle")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(Color.accentColor)
                }
                .accessibilityLabel("Download della stagione \(season)")
            }
        }
    }

    /// Prepara la conferma con il numero di episodi e una stima della dimensione:
    /// media degli episodi della serie già noti, altrimenti una richiesta HEAD al server.
    private func askSeasonDownload(_ season: Int, _ pending: [XtreamEpisode]) {
        downloads.setServerConnectionLimit(app.userInfo?.maxConnections)
        let known = episodes.compactMap { ep -> Int64? in
            guard let it = downloads.item(id: "ep:\(ep.id)"), it.totalBytes > 0 else { return nil }
            return it.totalBytes
        }
        let count = Int64(pending.count)
        if !known.isEmpty {
            let avg = known.reduce(Int64(0), +) / Int64(known.count)
            seasonAsk = SeasonDownloadAsk(kind: .download, season: season, episodes: pending, estimate: avg * count)
            return
        }
        guard let first = pending.first, let url = app.client?.playbackURL(episode: first) else {
            seasonAsk = SeasonDownloadAsk(kind: .download, season: season, episodes: pending, estimate: nil)
            return
        }
        estimatingSeason = season
        Task {
            let one = await downloads.estimateSize(of: url)
            estimatingSeason = nil
            seasonAsk = SeasonDownloadAsk(kind: .download, season: season, episodes: pending,
                                          estimate: one.map { $0 * count })
        }
    }

    /// Mette in coda gli episodi (stesso avvio del singolo episodio); quelli in pausa
    /// o falliti riprendono da dove erano arrivati.
    private func downloadSeason(_ eps: [XtreamEpisode]) {
        downloads.setServerConnectionLimit(app.userInfo?.maxConnections)
        for ep in eps {
            let key = "ep:\(ep.id)"
            switch downloads.item(id: key)?.state {
            case .paused, .failed: downloads.resume(id: key)
            case .completed, .downloading, .queued: continue
            default: startDownload(ep)
            }
        }
    }

    private var seasonAskShown: Binding<Bool> {
        Binding(get: { seasonAsk != nil }, set: { if !$0 { seasonAsk = nil } })
    }

    @ViewBuilder private func seasonAskActions(_ ask: SeasonDownloadAsk) -> some View {
        switch ask.kind {
        case .download:
            Button(ask.episodes.count == 1 ? "Scarica 1 episodio" : "Scarica \(ask.episodes.count) episodi") {
                downloadSeason(ask.episodes)
            }
            Button("Annulla", role: .cancel) {}
        case .cancel:
            Button(ask.episodes.count == 1 ? "Annulla 1 download" : "Annulla \(ask.episodes.count) download",
                   role: .destructive) {
                downloads.remove(ids: ask.episodes.map { "ep:\($0.id)" })
            }
            Button("Lascia continuare", role: .cancel) {}
        }
    }

    private func seasonAskMessage(_ ask: SeasonDownloadAsk) -> String {
        switch ask.kind {
        case .download:
            let n = ask.episodes.count
            let what = n == 1 ? "1 episodio" : "\(n) episodi"
            var lines: [String] = []
            if let est = ask.estimate {
                lines.append("\(what), circa \(downloads.formatBytes(est)).")
            } else {
                lines.append("\(what), dimensione non nota.")
            }
            if let free = downloads.freeBytes() {
                lines.append("Spazio libero: \(downloads.formatBytes(free)).")
                if let est = ask.estimate, est > free { lines.append("Attenzione: lo spazio potrebbe non bastare.") }
            }
            let maxN = downloads.maxConcurrent
            lines.append(maxN == 1 ? "Uno alla volta: gli altri restano in coda e partono da soli."
                                   : "Al massimo \(maxN) alla volta: gli altri restano in coda e partono da soli.")
            if downloads.wifiOnly { lines.append("Solo Wi-Fi attivo.") }
            return lines.joined(separator: "\n")
        case .cancel:
            return "I download non finiti di questa stagione vengono interrotti ed eliminati. Gli episodi già scaricati restano."
        }
    }
}

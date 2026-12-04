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

    private let colsGrid = [GridItem(.adaptive(minimum: 110), spacing: 12)]

    private var filtered: [XtreamSeries] {
        items.filter { s in
            (selectedCat == nil || s.categoryId == selectedCat) &&
            (!onlyFav || app.isFavorite("series", s.seriesId)) &&
            (search.isEmpty || s.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico le serie…")
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load(force: true) } }
                case .loaded:
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: cats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        CatalogStatusLine(kind: .series, count: filtered.count, noun: "serie")
                        ScrollView {
                            LazyVGrid(columns: colsGrid, spacing: 14) {
                                ForEach(filtered) { s in
                                    NavigationLink { SeriesDetailView(series: s) } label: {
                                        PosterCard(title: s.name, image: s.cover)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { FavMenuButton(kind: "series", id: s.seriesId) }
                                }
                            }
                            .padding(.horizontal)
                        }
                        .refreshable { await load(force: true) }
                    }
                }
            }
            .navigationTitle("Serie")
            .searchable(text: $search, prompt: "Cerca una serie")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    RefreshButton(kind: .series) { await load(force: true) }
                }
            }
            .settingsToolbar()
        }
        .task { if case .idle = state { await load() } }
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

    @State private var episodes: [XtreamEpisode] = []
    @State private var state: LoadState<Void> = .idle
    @State private var playURL: URL?
    @State private var playTitle = ""
    @State private var playKey: String?

    private var bySeason: [(season: Int, items: [XtreamEpisode])] {
        let groups = Dictionary(grouping: episodes) { $0.season ?? 0 }
        return groups.keys.sorted().map {
            ($0, (groups[$0] ?? []).sorted { ($0.episodeNum ?? 0) < ($1.episodeNum ?? 0) })
        }
    }

    var body: some View {
        Group {
            switch state {
            case .loading, .idle: StatusView(message: "Carico gli episodi…")
            case .failed(let m): StatusView(message: m, isError: true) { Task { await load() } }
            case .loaded:
                List {
                    ForEach(bySeason, id: \.season) { group in
                        Section("Stagione \(group.season)") {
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
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { app.toggleFavorite("series", series.seriesId) } label: {
                    Image(systemName: app.isFavorite("series", series.seriesId) ? "star.fill" : "star")
                }
            }
        }
        .task { if case .idle = state { await load() } }
        .fullScreenCover(item: $playURL) { url in
            PlayerView(url: url, title: playTitle, live: false, resumeKey: playKey)
        }
    }

    private func play(_ ep: XtreamEpisode) {
        playTitle = ep.title ?? series.name
        playKey = "ep:\(ep.id)"
        // Se l'episodio è stato scaricato, riproduci il FILE LOCALE.
        if let local = downloads.localURL(for: "ep:\(ep.id)") { playURL = local; return }
        guard let url = app.client?.playbackURL(episode: ep) else { return }
        playURL = url
    }

    private func startDownload(_ ep: XtreamEpisode) {
        guard let url = app.client?.playbackURL(episode: ep) else { return }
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
        case .downloading:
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
            state = .loaded(())
        } catch { state = .failed(errorText(error)) }
    }
}

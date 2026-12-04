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
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load() } }
                case .loaded:
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: cats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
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
                    }
                }
            }
            .navigationTitle("Serie")
            .searchable(text: $search, prompt: "Cerca una serie")
        }
        .task { if case .idle = state { await load() } }
    }

    private func load() async {
        state = .loading
        do {
            let r = try await app.seriesCatalog()
            cats = r.cats; items = r.items
            state = .loaded(())
        } catch { state = .failed(errorText(error)) }
    }
}

struct SeriesDetailView: View {
    @EnvironmentObject var app: AppState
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
                                        Image(systemName: "play.circle").foregroundStyle(Color.accentColor)
                                    }
                                }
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
        guard let url = app.client?.playbackURL(episode: ep) else { return }
        playTitle = ep.title ?? series.name
        playKey = "ep:\(ep.id)"
        playURL = url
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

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

    private let colsGrid = [GridItem(.adaptive(minimum: 110), spacing: 12)]

    private var filtered: [XtreamVODStream] {
        items.filter { m in
            (selectedCat == nil || m.categoryId == selectedCat) &&
            (!onlyFav || app.isFavorite("movie", m.streamId)) &&
            (search.isEmpty || m.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico i film…")
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load() } }
                case .loaded:
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: cats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        ScrollView {
                            LazyVGrid(columns: colsGrid, spacing: 14) {
                                ForEach(filtered) { m in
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
                }
            }
            .navigationTitle("Film")
            .searchable(text: $search, prompt: "Cerca un film")
        }
        .task { if case .idle = state { await load() } }
    }

    private func load() async {
        state = .loading
        do {
            let r = try await app.vod()
            cats = r.cats; items = r.items
            state = .loaded(())
        } catch { state = .failed(errorText(error)) }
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
            AsyncImage(url: image.flatMap { URL(string: $0) }) { phase in
                switch phase {
                case .success(let img): img.resizable().scaledToFill()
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

// Dettaglio film: trama, metadati, Play con ripresa visione.
struct MovieDetailView: View {
    @EnvironmentObject var app: AppState
    let movie: XtreamVODStream

    @State private var info: XtreamVODInfo?
    @State private var loading = true
    @State private var playURL: URL?

    private var resumeKey: String { "movie:\(movie.streamId)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    Poster(url: info?.cover ?? movie.icon, width: 120, height: 180, corner: 12)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(movie.name).font(.title3).bold()
                        if let g = info?.genre, !g.isEmpty { metaLine("Genere", g) }
                        if let r = info?.releaseDate, !r.isEmpty { metaLine("Uscita", r) }
                        if let r = info?.rating, !r.isEmpty { metaLine("Voto", r) }
                        if let d = info?.director, !d.isEmpty { metaLine("Regia", d) }
                    }
                    Spacer()
                }

                HStack {
                    Button { play() } label: {
                        Label(app.resumePosition(resumeKey) > 5 ? "Riprendi" : "Guarda",
                              systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button { app.toggleFavorite("movie", movie.streamId) } label: {
                        Image(systemName: app.isFavorite("movie", movie.streamId) ? "star.fill" : "star")
                    }
                    .buttonStyle(.bordered)
                }

                if app.resumePosition(resumeKey) > 5 {
                    Text("Ripresa da \(timeLabel(app.resumePosition(resumeKey)))")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let plot = info?.cast, !plot.isEmpty { metaLine("Cast", plot) }
                if let plot = info?.plot, !plot.isEmpty {
                    Text(plot).font(.subheadline).foregroundStyle(.secondary)
                } else if loading {
                    ProgressView()
                }
            }
            .padding()
        }
        .navigationTitle(movie.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadInfo() }
        .fullScreenCover(item: $playURL) { url in
            PlayerView(url: url, title: movie.name, live: false, resumeKey: resumeKey)
        }
    }

    private func metaLine(_ k: String, _ v: String) -> some View {
        (Text(k + ": ").foregroundColor(.secondary) + Text(v)).font(.caption)
    }

    private func timeLabel(_ s: Double) -> String {
        let t = Int(s); return String(format: "%d:%02d", t / 60, t % 60)
    }

    private func play() {
        let ext = info?.containerExtension ?? movie.containerExtension
        guard let url = app.client?.movieURL(streamId: movie.streamId, ext: ext) else { return }
        playURL = url
    }

    private func loadInfo() async {
        loading = true
        defer { loading = false }
        guard let c = app.client else { return }
        info = try? await c.vodInfo(streamId: movie.streamId)
    }
}

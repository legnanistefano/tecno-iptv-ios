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
                                    Button { sheetChannel = ch } label: {
                                        Label(ch.name, systemImage: "tv").lineLimit(1)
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
        }
        .task { await prepare() }
        .sheet(item: $sheetChannel) { ch in ChannelSheet(channel: ch) }
    }

    private func prepare() async {
        guard !ready else { return }
        // Usa le cache già caricate dalle altre schede (o le popola ora).
        if let l = try? await app.live() { live = l.items }
        if let m = try? await app.vod() { movies = m.items }
        if let s = try? await app.seriesCatalog() { series = s.items }
        ready = true
    }
}

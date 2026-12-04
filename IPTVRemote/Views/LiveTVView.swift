import SwiftUI
import XtreamKit

struct LiveTVView: View {
    @EnvironmentObject var app: AppState

    @State private var cats: [XtreamCategory] = []
    @State private var items: [XtreamLiveStream] = []
    @State private var selectedCat: String?
    @State private var search = ""
    @State private var onlyFav = false
    @State private var state: LoadState<Void> = .idle
    @State private var sheetChannel: XtreamLiveStream?

    private var filtered: [XtreamLiveStream] {
        items.filter { ch in
            (selectedCat == nil || ch.categoryId == selectedCat) &&
            (!onlyFav || app.isFavorite("live", ch.streamId)) &&
            (search.isEmpty || ch.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico i canali…")
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load() } }
                case .loaded:
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: cats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        List(filtered) { ch in
                            Button { sheetChannel = ch } label: { row(ch) }
                                .contextMenu { favButton("live", ch.streamId, ch.name) }
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .navigationTitle("Live TV")
            .searchable(text: $search, prompt: "Cerca un canale")
        }
        .task { if case .idle = state { await load() } }
        .sheet(item: $sheetChannel) { ch in ChannelSheet(channel: ch) }
    }

    private func row(_ ch: XtreamLiveStream) -> some View {
        HStack(spacing: 12) {
            Poster(url: ch.icon, contentMode: .fit)
            Text(ch.name).lineLimit(2)
            Spacer()
            if app.isFavorite("live", ch.streamId) {
                Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
            }
            if ch.tvArchive {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        state = .loading
        do {
            let r = try await app.live()
            cats = r.cats; items = r.items
            state = .loaded(())
        } catch { state = .failed(errorText(error)) }
    }
}

// Pulsante filtro "solo preferiti"
struct FavFilterButton: View {
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: {
            Image(systemName: on ? "star.fill" : "star")
                .foregroundStyle(on ? .yellow : .secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(.trailing, 4)
    }
}

// Menu contestuale: aggiungi/togli preferito
@ViewBuilder
func favButton(_ kind: String, _ id: String, _ name: String) -> some View {
    FavMenuButton(kind: kind, id: id)
}

struct FavMenuButton: View {
    @EnvironmentObject var app: AppState
    let kind: String
    let id: String
    var body: some View {
        Button {
            app.toggleFavorite(kind, id)
        } label: {
            if app.isFavorite(kind, id) {
                Label("Togli dai preferiti", systemImage: "star.slash")
            } else {
                Label("Aggiungi ai preferiti", systemImage: "star")
            }
        }
    }
}

// Scheda canale: EPG (in onda / a seguire) + Play Live + Catchup per i canali con archivio.
struct ChannelSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let channel: XtreamLiveStream

    @State private var epg: [XtreamEPGEntry] = []
    @State private var loading = true
    @State private var playURL: URL?
    @State private var playTitle = ""

    private var now: Date { Date() }
    private var current: [XtreamEPGEntry] { epg.filter { $0.start <= now && $0.stop > now } }
    private var upcoming: [XtreamEPGEntry] { epg.filter { $0.start > now }.prefix(8).map { $0 } }
    private var past: [XtreamEPGEntry] { epg.filter { $0.stop <= now }.suffix(20).reversed().map { $0 } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { playLive() } label: {
                        Label("Guarda in diretta", systemImage: "play.fill")
                    }
                    Button { app.toggleFavorite("live", channel.streamId) } label: {
                        if app.isFavorite("live", channel.streamId) {
                            Label("Togli dai preferiti", systemImage: "star.slash")
                        } else {
                            Label("Aggiungi ai preferiti", systemImage: "star")
                        }
                    }
                }

                if loading {
                    Section { HStack { ProgressView(); Text("Carico la guida…").foregroundStyle(.secondary) } }
                } else {
                    if let c = current.first {
                        Section("In onda") { epgRow(c) }
                    }
                    if !upcoming.isEmpty {
                        Section("A seguire") { ForEach(upcoming) { epgRow($0) } }
                    }
                    if channel.tvArchive && !past.isEmpty {
                        Section("Catchup (rivedi)") {
                            ForEach(past) { p in
                                Button { playCatchup(p) } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(p.title).lineLimit(1)
                                            Text("\(Fmt.clock(p.start)) · \(Fmt.day(p.start))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.counterclockwise.circle")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                    if epg.isEmpty {
                        Section { Text("Guida non disponibile per questo canale.").foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle(channel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .task { await loadEPG() }
            .fullScreenCover(item: $playURL) { url in
                PlayerView(url: url, title: playTitle, live: true)
            }
        }
    }

    private func epgRow(_ e: XtreamEPGEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(e.title).font(.subheadline)
            Text("\(Fmt.clock(e.start)) – \(Fmt.clock(e.stop))").font(.caption).foregroundStyle(.secondary)
            if !e.description.isEmpty {
                Text(e.description).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func playLive() {
        guard let url = app.client?.playbackURL(live: channel) else { return }
        playTitle = channel.name; playURL = url
    }

    private func playCatchup(_ p: XtreamEPGEntry) {
        guard let c = app.client else { return }
        let mins = max(1, Int(p.stop.timeIntervalSince(p.start) / 60))
        Task { @MainActor in
            let url = await c.catchupURL(streamId: channel.streamId, start: p.start, durationMinutes: mins)
            if let url { playTitle = p.title; playURL = url }
        }
    }

    private func loadEPG() async {
        loading = true
        defer { loading = false }
        guard let c = app.client else { return }
        if let table = try? await c.epgTable(streamId: channel.streamId), !table.isEmpty {
            epg = table
        } else {
            epg = (try? await c.shortEPG(streamId: channel.streamId, limit: 20)) ?? []
        }
    }
}

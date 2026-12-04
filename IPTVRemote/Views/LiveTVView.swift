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
    @State private var launch: LiveLaunch?
    @State private var now = Date()
    @AppStorage("sortLive") private var sort = 0

    private var hidden: Set<String> { app.hiddenCategoryIDs(cats) }
    private var visibleCats: [XtreamCategory] { cats.filter { !hidden.contains($0.id) } }

    private var filtered: [XtreamLiveStream] {
        let h = hidden
        let list = items.filter { ch in
            !h.contains(ch.categoryId ?? "") &&
            (selectedCat == nil || ch.categoryId == selectedCat) &&
            (!onlyFav || app.isFavorite("live", ch.streamId)) &&
            (search.isEmpty || ch.name.localizedCaseInsensitiveContains(search))
        }
        return sort == 1 ? CatalogSort.byName(list) { $0.name } : list
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico i canali…")
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load(force: true) } }
                case .loaded:
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: visibleCats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        CatalogStatusLine(kind: .live, count: filtered.count, noun: "canali")
                        List(filtered) { ch in
                            row(ch)
                                .contentShape(Rectangle())
                                .onTapGesture { play(ch) }      // tocco = parte subito
                                .contextMenu {
                                    Button { play(ch) } label: { Label("Guarda", systemImage: "play.fill") }
                                    Button { sheetChannel = ch } label: {
                                        Label(ch.tvArchive ? "Guida e catchup" : "Guida TV", systemImage: "list.bullet.rectangle")
                                    }
                                    favButton("live", ch.streamId, ch.name)
                                }
                        }
                        .listStyle(.plain)
                        .refreshable { await load(force: true) }
                    }
                }
            }
            .navigationTitle("Live TV")
            .searchable(text: $search, prompt: "Cerca un canale")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    NavigationLink {
                        GuideView(channels: filtered) { ch in play(ch) }
                    } label: {
                        Image(systemName: "list.bullet.rectangle")
                    }
                    .accessibilityLabel("Guida TV")
                    SortMenu(selection: $sort, options: ["Ordine del fornitore", "Nome (A-Z)"])
                    RefreshButton(kind: .live) { await load(force: true) }
                }
            }
            .settingsToolbar()
        }
        .task { if case .idle = state { await load() } }
        // "Aggiorna adesso" dalle Impostazioni o da un'altra scheda: mostra la lista nuova.
        .onChange(of: app.catalogUpdated[.live]) { _ in
            if case .loaded = state { Task { await load() } }
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
        .onChange(of: hidden) { h in if let c = selectedCat, h.contains(c) { selectedCat = nil } }
        .sheet(item: $sheetChannel) { ch in ChannelSheet(channel: ch) }
        .fullScreenCover(item: $launch) { l in
            PlayerView(url: l.url, title: l.channels[l.index].name, live: true,
                       channels: l.channels, channelIndex: l.index)
        }
    }

    private func row(_ ch: XtreamLiveStream) -> some View {
        HStack(spacing: 12) {
            Poster(url: ch.icon, contentMode: .fit)
            VStack(alignment: .leading, spacing: 3) {
                Text(ch.name).lineLimit(1)
                if let p = app.epg.current(for: ch.epgChannelId, at: now) {
                    Text(p.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    ProgressView(value: p.progress(at: now))
                        .tint(.accentColor)
                        .scaleEffect(x: 1, y: 0.6, anchor: .center)
                        .frame(maxWidth: 160)
                }
            }
            Spacer(minLength: 4)
            if app.isFavorite("live", ch.streamId) {
                Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
            }
            if ch.tvArchive {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).font(.caption)
            }
            // ⓘ = guida TV e catchup (il tocco sulla riga avvia la diretta).
            Button { sheetChannel = ch } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Guida TV di \(ch.name)")
        }
    }

    private func play(_ ch: XtreamLiveStream) {
        let list = filtered
        guard let i = list.firstIndex(where: { $0.id == ch.id }),
              let url = app.client?.playbackURL(live: ch) else { return }
        launch = LiveLaunch(url: url, channels: list, index: i)
    }

    /// Prima la copia salvata (subito), poi, se è vecchia, l'aggiornamento dal server.
    private func load(force: Bool = false) async {
        if items.isEmpty { state = .loading }
        do {
            let r = try await app.live(force: force)
            cats = r.cats; items = r.items
            state = .loaded(())
            app.ensureEPG()          // "ora in onda" sotto ogni canale
            if !force && app.isStale(.live), let n = try? await app.live(force: true) {
                cats = n.cats; items = n.items
            }
        } catch {
            if items.isEmpty { state = .failed(errorText(error)) }
        }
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
    @State private var playingCatchup = false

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
            // Liste M3U: la guida della playlist può arrivare dopo l'apertura della scheda.
            .onChange(of: app.epg.builtAt) { _ in
                if app.isM3U { epg = m3uEntries() }
            }
            .fullScreenCover(item: $playURL) { url in
                PlayerView(url: url, title: playTitle, live: !playingCatchup)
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
        playingCatchup = false
        playTitle = channel.name; playURL = url
    }

    private func playCatchup(_ p: XtreamEPGEntry) {
        guard let c = app.client else { return }
        let mins = max(1, Int(p.stop.timeIntervalSince(p.start) / 60))
        Task { @MainActor in
            let url = await c.catchupURL(streamId: channel.streamId, start: p.start, durationMinutes: mins)
            if let url { playingCatchup = true; playTitle = p.title; playURL = url }
        }
    }

    private func loadEPG() async {
        loading = true
        defer { loading = false }
        guard let c = app.client else { return }
        if c.isM3U {
            app.ensureEPG()          // scarica/legge la guida della playlist se manca
            epg = m3uEntries()
            return
        }
        if let table = try? await c.epgTable(streamId: channel.streamId), !table.isEmpty {
            epg = table
        } else {
            epg = (try? await c.shortEPG(streamId: channel.streamId, limit: 20)) ?? []
        }
    }

    /// Liste M3U: la guida è quella della url-tvg della playlist, già indicizzata in app.epg.
    private func m3uEntries() -> [XtreamEPGEntry] {
        app.epg.programs(for: channel.epgChannelId).map {
            XtreamEPGEntry(title: $0.title, description: $0.desc, start: $0.start, stop: $0.stop, nowPlaying: false)
        }
    }
}

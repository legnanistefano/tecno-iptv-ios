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
    @State private var showCategoryManager = false
    @State private var openingPending = false
    /// Guida TV aperta sopra la lista: la sua scheda canale si chiude da sola
    /// a un promemoria, ma va lasciato il tempo all'animazione.
    @State private var guideOpen = false
    /// Multischermo (2 o 4 canali insieme).
    @State private var showMultiView = false
    /// Guida TV aperta da Siri / widget (tecno://tab/guida).
    @State private var guideFromLink = false
    @AppStorage("sortLive") private var sort = 0
    // >>> onda5-social
    /// Lettori delle anteprime (tieni premuto un canale).
    @StateObject private var previews = ChannelPreviewCenter()
    @AppStorage(ChannelPreviewPrefs.key) private var previewOnHold = true
    /// Categorie per adulti col controllo genitori attivo: niente anteprima (anche se sbloccate).
    private var noPreviewCats: Set<String> {
        guard app.parentalEnabled else { return [] }
        return Set(cats.filter { app.isAdultCategory($0) }.map { $0.id })
    }
    // <<< onda5-social

    /// Categorie escluse: controllo genitori + nascoste a mano.
    private var hidden: Set<String> { app.excludedCategoryIDs(cats, kind: .live) }
    private var visibleCats: [XtreamCategory] {
        let h = hidden
        return app.orderedCategories(cats, kind: .live).filter { !h.contains($0.id) }
    }

    /// Tutti i canali visibili (senza filtri di categoria/ricerca/preferiti), ordinati.
    private var allVisible: [XtreamLiveStream] {
        let h = hidden
        let list = items.filter { !h.contains($0.categoryId ?? "") }
        return sort == 1 ? CatalogSort.byName(list) { $0.name } : list
    }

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

    /// "Visti di recente": solo senza filtri attivi.
    private var showRecents: Bool { selectedCat == nil && search.isEmpty && !onlyFav }

    private var recentChannels: [XtreamLiveStream] {
        let ids = app.recentChannelIDs
        guard !ids.isEmpty else { return [] }
        let h = hidden
        let wanted = Set(ids)
        var byId: [String: XtreamLiveStream] = [:]
        for ch in items where wanted.contains(ch.streamId) && byId[ch.streamId] == nil {
            byId[ch.streamId] = ch
        }
        return ids.compactMap { byId[$0] }.filter { !h.contains($0.categoryId ?? "") }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading, .idle: StatusView(message: "Carico i canali…", loading: true)
                case .failed(let m): StatusView(message: m, isError: true) { Task { await load(force: true) } }
                case .loaded:
                    // Filtro e ordinamento calcolati una volta per aggiornamento della vista.
                    let list = filtered
                    VStack(spacing: 0) {
                        HStack {
                            CategoryChips(categories: visibleCats, selected: $selectedCat)
                            FavFilterButton(on: $onlyFav)
                        }
                        CatalogStatusLine(kind: .live, count: list.count, noun: "canali")
                        channelList(list)
                    }
                }
            }
            .navigationTitle("Live TV")
            .searchable(text: $search, prompt: "Cerca un canale")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showMultiView = true } label: {
                        Image(systemName: "rectangle.split.2x2")
                    }
                    .disabled(items.isEmpty)
                    .accessibilityLabel("Multischermo")
                    // La guida si costruisce solo all'apertura (navigationDestination qui sotto),
                    // non a ogni aggiornamento della lista.
                    Button { guideFromLink = true } label: {
                        Image(systemName: "list.bullet.rectangle")
                    }
                    .accessibilityLabel("Guida TV")
                    Button { showCategoryManager = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Gestisci categorie")
                    SortMenu(selection: $sort, options: ["Ordine del fornitore", "Nome (A-Z)"])
                    RefreshButton(kind: .live) { await load(force: true) }
                }
            }
            .settingsToolbar()
            .fullScreenCover(isPresented: $showMultiView) {
                MultiViewScreen(channels: allVisible, categoryChannels: filtered)
                    .environmentObject(app)
            }
            .navigationDestination(isPresented: $guideFromLink) {
                GuideView(channels: filtered) { ch in play(ch) }
                    .onAppear { guideOpen = true }
                    .onDisappear { guideOpen = false }
            }
        }
        .task { if case .idle = state { await load() } }
        // "Riguarda" dalla Home: la cartella dei replay del fornitore.
        .onReceive(app.$pendingLiveCategory) { id in
            guard let id else { return }
            Task { @MainActor in app.pendingLiveCategory = nil }
            search = ""; onlyFav = false; selectedCat = id
        }
        // "Apri la guida" (Siri, widget): la Guida TV sopra la lista dei canali.
        .onReceive(app.$pendingOpenGuide) { open in
            guard open else { return }
            Task { @MainActor in app.pendingOpenGuide = false }
            if !guideOpen { guideFromLink = true }
        }
        // "Aggiorna adesso" dalle Impostazioni o da un'altra scheda: mostra la lista nuova.
        .onChange(of: app.catalogUpdated[.live]) { _ in
            if case .loaded = state { Task { await load() } }
        }
        .onReceive(Self.minuteTick) { now = $0 }
        .onChange(of: hidden) { h in if let c = selectedCat, h.contains(c) { selectedCat = nil } }
        // Tocco su un promemoria: apri quel canale (anche se la lista non è ancora caricata).
        .onReceive(app.$pendingLiveStreamID) { id in
            if id != nil { Task { await openPending() } }
        }
        .sheet(item: $sheetChannel) { ch in ChannelSheet(channel: ch) }
        .sheet(isPresented: $showCategoryManager) {
            CategoryManagerView(kind: .live, categories: cats)
                .environmentObject(app)
        }
        .fullScreenCover(item: $launch) { l in
            // onda5-social: adoptedPlayer = lettore dell'anteprima ("Guarda" dal menu).
            PlayerView(url: l.url, title: l.channels[l.index].name, live: true,
                       channels: l.channels, channelIndex: l.index,
                       adoptedPlayer: l.player)
        }
    }

    /// Un solo timer condiviso (creato nel body ripartirebbe a ogni aggiornamento).
    private static let minuteTick = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private func channelList(_ list: [XtreamLiveStream]) -> some View {
        List {
            if showRecents && !recentChannels.isEmpty {
                Section {
                    recentsRow
                } header: {
                    Text("Visti di recente")
                }
                Section {
                    channelRows(list)
                } header: {
                    Text("Tutti i canali")
                }
            } else {
                channelRows(list)
            }
        }
        .listStyle(.plain)
        .refreshable { await load(force: true) }
        .overlay {
            if list.isEmpty {
                StatusView(message: onlyFav
                           ? "Nessun preferito qui.\nTieni premuto un canale e scegli «Aggiungi ai preferiti»."
                           : (search.isEmpty ? "Nessun canale in questa categoria." : "Nessun risultato per «\(search)»."))
            }
        }
    }

    private func channelRows(_ list: [XtreamLiveStream]) -> some View {
        let noPreview = noPreviewCats      // onda5-social
        return ForEach(list) { ch in
            row(ch)
                .contentShape(Rectangle())
                .onTapGesture { play(ch) }      // tocco = parte subito
                // >>> onda5-social: tieni premuto = anteprima dal vivo + menu
                .channelPreviewMenu(ch, app: app, center: previews,
                                    enabled: previewOnHold && !noPreview.contains(ch.categoryId ?? "")) {
                    Button { play(ch, adopt: true) } label: { Label("Guarda", systemImage: "play.fill") }
                    Button { sheetChannel = ch } label: {
                        Label(ch.tvArchive ? "Guida e catchup" : "Guida TV", systemImage: "list.bullet.rectangle")
                    }
                    favButton("live", ch.streamId, ch.name)
                    Button { openInMultiView(ch) } label: {
                        Label("Apri nel multischermo", systemImage: "rectangle.split.2x2")
                    }
                }
                // <<< onda5-social
        }
    }

    /// Fila orizzontale compatta dei canali visti di recente (logo + nome).
    private var recentsRow: some View {
        let noPreview = noPreviewCats      // onda5-social
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(recentChannels) { ch in
                    VStack(spacing: 4) {
                        Poster(url: ch.icon, width: 64, height: 64, corner: 12, contentMode: .fit)
                        Text(ch.name)
                            .font(.caption2)
                            .lineLimit(1)
                            .frame(width: 72)
                    }
                    .contentShape(Rectangle())
                    // Parte nel contesto della lista completa (zapping su tutti i canali).
                    .onTapGesture { play(ch, in: allVisible) }
                    // onda5-social: anteprima dal vivo anche sui recenti.
                    .channelPreviewMenu(ch, app: app, center: previews,
                                        enabled: previewOnHold && !noPreview.contains(ch.categoryId ?? "")) {
                        Button { play(ch, in: allVisible, adopt: true) } label: { Label("Guarda", systemImage: "play.fill") }
                        Button { sheetChannel = ch } label: {
                            Label(ch.tvArchive ? "Guida e catchup" : "Guida TV", systemImage: "list.bullet.rectangle")
                        }
                        Button(role: .destructive) { app.removeRecentChannel(ch.streamId) } label: {
                            Label("Togli dai recenti", systemImage: "clock.badge.xmark")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .listRowInsets(EdgeInsets())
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

    private func play(_ ch: XtreamLiveStream, adopt: Bool = false) {
        play(ch, in: filtered, adopt: adopt)
    }

    /// Avvia `ch` con `list` come lista per lo zapping.
    /// `adopt` (onda5-social): "Guarda" dal menu con anteprima, lo schermo intero
    /// continua il flusso del lettore dell'anteprima invece di riaprirlo.
    private func play(_ ch: XtreamLiveStream, in list: [XtreamLiveStream], adopt: Bool = false) {
        guard let i = list.firstIndex(where: { $0.id == ch.id }),
              let url = app.client?.playbackURL(live: ch) else { return }
        app.noteRecentChannel(ch.streamId)
        // >>> onda5-fix
        // Sempre: anche un tocco normale riprende il lettore dell'anteprima ancora vivo;
        // altrimenti le anteprime si chiudono subito (un flusso alla volta).
        let lent = previews.claim(streamId: ch.streamId, url: url)
        if lent == nil { previews.stopAll() }
        // <<< onda5-fix
        launch = LiveLaunch(url: url, channels: list, index: i, player: lent)
    }

    // >>> onda5-social
    /// "Apri nel multischermo": il canale va in cima ai recenti, quindi nel primo riquadro (con l'audio).
    private func openInMultiView(_ ch: XtreamLiveStream) {
        previews.stopAll()          // un flusso alla volta: l'anteprima si chiude subito
        app.noteRecentChannel(ch.streamId)
        showMultiView = true
    }
    // <<< onda5-social

    /// Apre il canale richiesto da un promemoria (`app.pendingLiveStreamID`).
    private func openPending() async {
        guard !openingPending, app.pendingLiveStreamID != nil else { return }
        openingPending = true
        defer { openingPending = false }
        // Lista non ancora pronta: basta la copia salvata (niente attese di rete).
        if items.isEmpty, let r = try? await app.live() {
            cats = r.cats; items = r.items
            state = .loaded(())
        }
        guard let id = app.pendingLiveStreamID else { return }
        app.pendingLiveStreamID = nil
        // Chiudi tutto prima: un'altra presentazione non potrebbe comparire. Qui si chiude
        // ciò che apre questa scheda (player, scheda canale, gestione categorie); player,
        // schede canale, gestione categorie e Impostazioni aperti altrove (anche da altre
        // schede) si chiudono da soli appena cambia `pendingLiveStreamID`. Si aspetta sempre
        // che le chiusure finiscano prima di aprire il player.
        launch = nil
        sheetChannel = nil
        showCategoryManager = false
        try? await Task.sleep(nanoseconds: 700_000_000)
        let all = allVisible
        if let ch = all.first(where: { $0.streamId == id }) {
            play(ch, in: all)
        } else if let ch = items.first(where: { $0.streamId == id }),
                  !app.hiddenCategoryIDs(cats).contains(ch.categoryId ?? "") {
            // Canale in una categoria nascosta a mano: si apre da solo (mai se bloccato dal PIN).
            play(ch, in: [ch])
        }
        // Arrivato un altro promemoria nel frattempo: gestiscilo appena finito questo.
        if app.pendingLiveStreamID != nil { Task { await openPending() } }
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
        .accessibilityLabel("Solo preferiti")
        .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : [])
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
    @State private var reminderDenied = false
    @ObservedObject private var reminders = ReminderManager.shared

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
                        Section("A seguire") {
                            ForEach(upcoming) { e in
                                HStack(alignment: .top) {
                                    epgRow(e)
                                    Spacer(minLength: 8)
                                    reminderBell(e)
                                }
                                .contextMenu { reminderMenuButton(e) }
                            }
                        }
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ReminderLeadMenu() }
            }
            .task { await loadEPG() }
            // Liste M3U: la guida della playlist può arrivare dopo l'apertura della scheda.
            .onChange(of: app.epg.builtAt) { _ in
                if app.isM3U { epg = m3uEntries() }
            }
            .onAppear { reminders.pruneExpired() }
            // Tocco su un promemoria: chiudi la scheda (anche se aperta da Cerca o dalla Guida TV).
            .onReceive(app.$pendingLiveStreamID) { id in if id != nil { dismiss() } }
            // Link tecno://tab/… o ricerca (widget, Siri): chiudi la scheda (e il suo player).
            .onReceive(app.$pendingTab) { t in if t != nil { dismiss() } }
            .onReceive(app.$pendingSearch) { q in if q != nil { dismiss() } }
            .reminderDeniedAlert($reminderDenied)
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

    // Campanella dei programmi futuri: tocco = "Ricordamelo" / "Annulla promemoria".
    private func reminderBell(_ e: XtreamEPGEntry) -> some View {
        let on = reminders.isScheduled(scope: app.listScope, streamId: channel.streamId, start: e.start)
        return Button { toggleReminder(e) } label: {
            Image(systemName: on ? "bell.fill" : "bell")
                .foregroundStyle(on ? Color.yellow : Color.accentColor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(on ? "Annulla promemoria" : "Ricordamelo")
    }

    @ViewBuilder private func reminderMenuButton(_ e: XtreamEPGEntry) -> some View {
        if reminders.isScheduled(scope: app.listScope, streamId: channel.streamId, start: e.start) {
            Button { toggleReminder(e) } label: { Label("Annulla promemoria", systemImage: "bell.slash") }
        } else {
            Button { toggleReminder(e) } label: { Label("Ricordamelo", systemImage: "bell") }
        }
    }

    private func toggleReminder(_ e: XtreamEPGEntry) {
        let scope = app.listScope
        let streamId = channel.streamId, name = channel.name
        let title = e.title, start = e.start
        Task { @MainActor in
            let ok = await ReminderManager.shared.toggle(scope: scope, streamId: streamId, channelName: name,
                                                         title: title, start: start)
            if !ok { reminderDenied = true }
        }
    }

    private func playLive() {
        guard let url = app.client?.playbackURL(live: channel) else { return }
        app.noteRecentChannel(channel.streamId)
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

import SwiftUI
import Combine
import XtreamKit

// Una piattaforma aperta: scheda della barra in basso, pagine una sopra l'altra, fogli,
// lettore e avvisi. Le schermate osservano solo questo oggetto (`s`): inoltra anche i
// cambiamenti di preferiti, ripresa e download.

/// Pagine che si aprono sopra le schede di una piattaforma.
enum PRoute: Hashable {
    case title(PTitle)
    /// Griglia con un titolo in testata.
    case grid(String, [PTitle])
    case genre(String)
    /// Qualunque altra pagina della piattaforma (cerca, categoria, profilo…).
    case page(String)
}

/// Foglio dal basso.
struct PSheet: Identifiable {
    let id = UUID()
    let detents: Set<PresentationDetent>
    let view: AnyView
}

/// Conferma prima di scaricare o eliminare più puntate.
struct PAsk: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    var destructive = false
    let action: () -> Void
}

@MainActor
final class PlatformSession: ObservableObject {
    let id: PlatformID
    let app: AppState
    let store = PlatformStore.shared
    let downloads = DownloadManager.shared
    /// Aspetto: quello della piattaforma se nelle liste ci sono i suoi titoli, altrimenti la pagina comune.
    @Published private(set) var look: PlatformApp.Type

    /// Novità, classifiche, uscite e partite ufficiali, già pronte da disegnare.
    @Published private(set) var real: RealPage?
    @Published private(set) var shows: [RealShow] = []
    /// Titoli ufficiali che l'utente ha nelle sue liste: chiave -> il suo titolo.
    private(set) var mine: [String: PTitle] = [:]
    private var items: [String: RealItem] = [:]
    private var matching: Task<Void, Never>?
    private var clock: Task<Void, Never>?

    /// Scheda scelta nella barra in basso.
    @Published private(set) var tab: String
    /// Schede già aperte: restano vive, con la loro posizione.
    @Published private(set) var visited: Set<String>
    @Published var path: [PRoute] = []
    @Published var sheet: PSheet?
    @Published var ask: PAsk?
    @Published var playing: PPlay?
    @Published private(set) var toast: String?
    /// Titolo di cui si stanno chiedendo le puntate prima di partire.
    @Published private(set) var opening: String?
    /// Cresce a ogni tocco sulla scheda già attiva: la pagina torna in cima.
    @Published private(set) var scrollTop = 0
    /// Titoli della piattaforma, senza quelli nascosti.
    @Published private(set) var data: PlatformData

    private var bag = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?
    private var openTask: Task<Void, Never>?

    init(id: PlatformID, app: AppState, firstTab: String = "") {
        self.id = id
        self.app = app
        let empty = PlatformData(id: id, titles: [], genres: [], top10: [], channels: [])
        let all = PlatformStore.shared.data(id) ?? empty
        let dress: PlatformApp.Type = all.titles.isEmpty ? NewsApp.self : id.app
        look = dress
        data = all.without(PlatformStore.shared.hiddenIDs(on: id))
        let first = firstTab.isEmpty ? (dress.tabs.first?.id ?? "home") : firstTab
        tab = first
        visited = [first]
        if let r = PlatformStore.shared.takeOpenRoute() { path = [r] }
        PlatformStore.shared.session = self

        // objectWillChange arriva PRIMA del nuovo valore: si inoltra al giro dopo.
        store.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.storeChanged() }.store(in: &bag)
        app.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        // I download pubblicano l'avanzamento molte volte al secondo: ne basta uno.
        downloads.objectWillChange.throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        startReal(&bag)
    }
    deinit { clock?.cancel(); matching?.cancel() }

    private var hiddenCount = 0
    private var version = -1
    private func storeChanged() {
        let ids = store.hiddenIDs(on: id)
        if let d = store.data(id), ids.count != hiddenCount || version != store.version {
            hiddenCount = ids.count
            let fresh = version != store.version
            version = store.version
            data = d.without(ids)
            // Piattaforma aperta prima che le liste fossero lette: appena ci sono i titoli prende il suo aspetto, se nessuno ha ancora toccato niente.
            if look == NewsApp.self, let n = id.native, !d.titles.isEmpty, path.isEmpty, sheet == nil, playing == nil, visited.count < 2 {
                let first = n.tabs.first?.id ?? "home"
                look = n; visited = [first]; tab = first
            }
            if fresh { match() }
            if let real { shows = RealShow.make(real, self) }
        } else {
            objectWillChange.send()
        }
    }

    // MARK: navigazione

    func go(_ t: String) {
        if t == tab {
            if path.isEmpty { scrollTop += 1 } else { path = [] }
            return
        }
        path = []
        visited.insert(t)
        tab = t
    }
    func push(_ r: PRoute) {
        if case .title(let t) = r, t.real != nil { show(t); return }
        path.append(r)
    }
    func show(_ t: PTitle) {
        if let r = t.real {
            // Già uscito e nelle liste: la sua scheda, da cui si guarda. Altrimenti la scheda ufficiale.
            if let own = mine[r.key], !r.future { show(own) } else { openReal(t) }
            return
        }
        if sheet != nil { closeSheet { self.push(.title(t)) } } else { push(.title(t)) }
    }
    /// Freccia in alto a sinistra: pagina prima, oppure di nuovo Tecno.
    func back() { if path.isEmpty { exit() } else { path.removeLast() } }
    func exit() {
        openTask?.cancel()
        store.close()
    }

    // MARK: fogli e avvisi

    /// Domanda di conferma (chiude prima l'eventuale foglio aperto).
    func confirm(_ a: PAsk) { closeSheet { self.ask = a } }

    func present<V: View>(_ detents: Set<PresentationDetent> = [.medium, .large], @ViewBuilder _ view: () -> V) {
        sheet = PSheet(detents: detents, view: AnyView(view()))
    }
    /// Chiude il foglio e poi fa `after`: iOS non apre due cose insieme.
    func closeSheet(_ after: (() -> Void)? = nil) {
        guard sheet != nil else { after?(); return }
        sheet = nil
        guard let after else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            after()
        }
    }
    func say(_ text: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { toast = text }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { withAnimation(.easeIn(duration: 0.2)) { toast = nil } }
        }
    }
    func openSettings() {
        let app = self.app, dl = downloads
        settingsOpen = true
        present([.large]) { SettingsView(showsClose: true).environmentObject(app).environmentObject(dl) }
    }
    private var settingsOpen = false
    /// Impostazioni chiuse: cartelle nascoste e filtro possono essere cambiati.
    func sheetClosed() {
        guard settingsOpen, sheet == nil else { return }
        settingsOpen = false
        Task { @MainActor in await store.load(app: app) }
    }
    func openDownloads() {
        let app = self.app, dl = downloads
        present([.large]) { DownloadsView().environmentObject(app).environmentObject(dl) }
    }
    /// Pulsante "trasmetti" fuori dal lettore.
    func castHint() { say("Fai partire un video, poi tocca il pulsante della TV nel lettore") }

    // MARK: La mia lista, voti, nascondi

    func inList(_ t: PTitle) -> Bool { own(t).map { store.inList($0, app: app) } ?? false }
    func toggleList(_ t: PTitle, name: String = "La mia lista") {
        guard let t = own(t) else { say("In \(name) vanno solo i titoli delle tue liste"); return }
        say(store.toggleList(t, app: app) ? "Aggiunto a \(name)" : "Tolto da \(name)")
    }
    var myList: [PTitle] { store.list(app: app, platform: id) }
    func like(_ t: PTitle) -> Int { store.like(own(t) ?? t) }
    func setLike(_ t: PTitle, _ v: Int) { store.setLike(own(t) ?? t, v) }
    func hide(_ t: PTitle) {
        store.hide(t, on: id)
        if let o = own(t), o != t { store.hide(o, on: id) }
        say("Nascosto fino alla prossima apertura")
    }

    // MARK: Continua a guardare

    var resumes: [PResume] { store.resumes(app: app, platform: id) }
    func resume(of t: PTitle) -> PResume? { own(t).flatMap { store.resume(of: $0, app: app) } }
    func removeResume(_ r: PResume) { store.removeResume(r, app: app); say("Tolto da Continua a guardare") }
    /// 0...1 di una puntata (1 = vista).
    func progress(_ e: PEpisode) -> Double {
        if app.isWatched(e.key) { return 1 }
        guard let m = app.resumeInfo(e.key), m.duration > 0, app.resumePosition(e.key) >= 5 else { return 0 }
        return min(max(m.seconds / m.duration, 0), 1)
    }
    func isWatched(_ e: PEpisode) -> Bool { app.isWatched(e.key) }
    func minutesLeft(_ e: PEpisode) -> Int? {
        guard let m = app.resumeInfo(e.key), m.duration > 0, app.resumePosition(e.key) >= 5, !app.isWatched(e.key) else { return nil }
        return max(1, Int((m.duration - m.seconds) / 60))
    }

    // MARK: riproduzione

    /// Film: parte. Serie: la puntata da riprendere, altrimenti la prima.
    func play(_ t: PTitle, fromStart: Bool = false) {
        guard let t = own(t) else { openReal(t); return }
        start(t, episode: nil, fromStart: fromStart)
    }
    func play(_ e: PEpisode, of t: PTitle, fromStart: Bool = false) {
        start(t, episode: e, fromStart: fromStart)
    }
    func play(_ r: PResume) { play(r.title) }

    /// `episode` nil = quella da riprendere (o la prima). Se serve, prima chiede le puntate al server.
    private func start(_ t: PTitle, episode: PEpisode?, fromStart: Bool) {
        guard !busy else { return }
        starting = true
        if PLauncher.mustWait(t) { opening = t.id }
        openTask = Task { @MainActor in
            let ready = await PLauncher.prepare(t, episode: episode, fromStart: fromStart, app: app)
            if Task.isCancelled { return }      // annullato: opening e starting sono già a posto
            opening = nil; starting = false
            if let ready { launch(ready) } else {
                say(store.model(for: t).errorMessage ?? (t.isSeries ? "Nessuna puntata disponibile" : "Video non disponibile"))
            }
        }
    }
    /// Un video sta già partendo o è aperto: un secondo tocco non conta.
    private var starting = false
    private var busy: Bool { starting || playing != nil }
    func play(_ c: PChannel, in list: [PChannel] = [], variant: Int = 0) {
        guard !busy else { return }
        guard let p = PLauncher.channel(c, in: list, app: app, variant: variant) else { say("Canale non disponibile"); return }
        launch(p)
    }
    private var lastPlay: PPlay?
    private func launch(_ p: PPlay) {
        starting = true
        closeSheet { self.lastPlay = p; self.playing = p; self.starting = false }
    }
    // MARK: titoli ufficiali (il resto è in RealTitles.swift)

    func take(_ p: RealPage) {
        let fresh = Dictionary(p.righe.flatMap { $0.items }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Tutto quello che guarda `PFinder`: l'anno, per esempio, può arrivare dopo.
        func clue(_ l: [String: RealItem]) -> [String: [String]] { l.mapValues { ($0.names ?? []) + [$0.y ?? "", $0.k ?? ""] } }
        let names = clue(fresh) != clue(items)
        items = fresh
        real = p
        shows = RealShow.make(p, self)
        if names { match() }
        if p.sport, clock == nil {
            // Le partite cominciano e finiscono mentre si guarda la pagina.
            let me = id.rawValue
            clock = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    if Task.isCancelled || self == nil { return }
                    if self?.playing == nil { RealNews.shared.show(me) }
                }
            }
        }
    }
    /// Cerca i titoli ufficiali nelle liste dell'utente, lontano dallo schermo.
    private func match() {
        matching?.cancel()
        let list = items.values.filter { $0.ev == nil }, here = Set(data.titles.flatMap { t in t.rawIDs.map { "\(t.kind.rawValue):\($0)" } })
        guard !list.isEmpty else { return }
        matching = Task { @MainActor [weak self] in
            guard let f = await PlatformStore.shared.allTitles(), !Task.isCancelled else { return }
            let got = await Task.detached(priority: .utility) { list.reduce(into: [String: PTitle]()) { o, x in o[x.id] = f.find(x, here: here) } }.value
            guard let self, !Task.isCancelled else { return }
            // Quello della piattaforma ha anche le altre copie e le stagioni sparse.
            self.mine = got.mapValues { self.store.title($0.id) ?? $0 }
            self.store.adopt(Array(self.mine.values), on: self.id)
            if let p = self.real { self.shows = RealShow.make(p, self) }
        }
    }

    /// Lettore chiuso: aggiorna «Continua a guardare».
    func playerClosed() {
        if let p = lastPlay { store.playerClosed(p, app: app) }
        lastPlay = nil
    }
    func cancelOpening() { openTask?.cancel(); opening = nil; starting = false }

    // MARK: guida TV

    func now(_ c: PChannel) -> EPGProgram? { app.epg.current(for: c.epgID) }
    func next(_ c: PChannel) -> EPGProgram? { app.epg.next(for: c.epgID) }

    // MARK: download

    /// Chiave di download: `t.id` per un film, `e.key` per una puntata.
    func download(_ key: String) -> DownloadItem? { downloads.item(id: key) }
    func isDownloaded(_ key: String) -> Bool { downloads.isDownloaded(key) }

    /// Film: scarica, mette in pausa, riprende o (se pronto) chiede di eliminare.
    func toggleDownload(_ t: PTitle) {
        guard let t = own(t) else { say("Si scaricano solo i titoli delle tue liste"); return }
        guard !t.isSeries else { toggleMenuSeason(t); return }
        if let d = download(t.id) { return change(d, name: t.name) }
        let m = store.model(for: t)
        Task { @MainActor in
            await m.ready(app: app)      // serve il formato giusto del file
            let ext = m.movieExt ?? t.movie?.containerExtension
            guard let url = app.client?.movieURL(streamId: t.rawID, ext: ext) else { say("Download non disponibile"); return }
            downloads.setServerConnectionLimit(app.userInfo?.maxConnections)
            say(downloads.start(id: t.id, title: t.name, poster: t.poster, remoteURL: url, ext: ext) ? "Download avviato" : "Spazio insufficiente")
        }
    }
    func toggleDownload(_ e: PEpisode, of t: PTitle) {
        if let d = download(e.key) { return change(d, name: "\(t.name), S\(e.season) E\(e.number)") }
        downloads.setServerConnectionLimit(app.userInfo?.maxConnections)
        say(startDownload(e, of: t) ? "Download avviato" : "Download non riuscito")
    }
    private func change(_ d: DownloadItem, name: String) {
        switch d.state {
        case .downloading, .queued: downloads.pause(id: d.id); say("Download in pausa")
        case .paused, .failed: downloads.resume(id: d.id); say("Download ripreso")
        case .completed: askDelete([d], name: name)
        }
    }
    func askDelete(_ list: [DownloadItem], name: String) {
        guard !list.isEmpty else { return }
        let ids = list.map { $0.id }
        confirm(PAsk(title: list.count == 1 ? "Eliminare il download?" : "Eliminare \(list.count) download?", message: name,
                   button: "Elimina", destructive: true) { [weak self] in
            self?.downloads.remove(ids: ids)
            self?.say("Download eliminato")
        })
    }
    private func startDownload(_ e: PEpisode, of t: PTitle) -> Bool {
        guard let url = app.client?.playbackURL(episode: e.raw) else { return false }
        // Con la puntata dopo: senza rete si sa comunque che cosa viene.
        let all = store.model(for: t).allEpisodes
        let i = all.firstIndex(of: e)
        let after: PEpisode? = i.flatMap { $0 + 1 < all.count ? all[$0 + 1] : nil }
        var refs = [(key: e.key, ref: PLauncher.ref(e, t, next: after?.key))]
        if let after { refs.append((key: after.key, ref: PLauncher.ref(after, t))) }
        store.note(refs)
        return downloads.start(id: e.key, title: "\(t.name) · S\(e.season) E\(e.number) · \(e.name)", poster: t.poster,
                               remoteURL: url, ext: e.raw.containerExtension)
    }

    enum SeasonDownload { case none, partial, busy, done }
    func seasonState(_ s: PSeason) -> SeasonDownload {
        let st = s.episodes.map { download($0.key)?.state }
        if !st.isEmpty, st.allSatisfy({ $0 == .completed }) { return .done }
        if st.contains(where: { $0 == .downloading || $0 == .queued || $0 == .paused }) { return .busy }
        return st.contains(.completed) ? .partial : .none
    }
    /// Scarica quello che manca della stagione, o (se c'è già tutta) chiede di eliminarla. Sempre con conferma.
    func toggleSeason(_ s: PSeason, of t: PTitle) {
        let items = s.episodes.compactMap { download($0.key) }
        if seasonState(s) == .done { askDelete(items, name: "\(t.name), \(s.label)"); return }
        let todo = s.episodes.filter { e in
            let st = download(e.key)?.state
            return st != .completed && st != .downloading && st != .queued
        }
        guard !todo.isEmpty else { say("La stagione è già in download"); return }
        var lines = [t.name]
        let sizes = items.map { $0.totalBytes }.filter { $0 > 0 }
        if !sizes.isEmpty {
            let avg = sizes.reduce(Int64(0), +) / Int64(sizes.count)
            lines.append("Circa \(downloads.formatBytes(avg * Int64(todo.count)))")
        }
        if let free = downloads.freeBytes() { lines.append("Spazio libero: \(downloads.formatBytes(free))") }
        confirm(PAsk(title: "Scaricare \(todo.count == 1 ? "1 puntata" : "\(todo.count) puntate")?", message: lines.joined(separator: "\n"),
                   button: "Scarica") { [weak self] in
            guard let self else { return }
            self.downloads.setServerConnectionLimit(self.app.userInfo?.maxConnections)
            for e in todo {
                if self.download(e.key) != nil { self.downloads.resume(id: e.key) } else { _ = self.startDownload(e, of: t) }
            }
            self.say("Download avviato")
        })
    }

    /// Stagione di cui si occupa il menu di una locandina: quella che si sta guardando.
    private func menuSeason(_ t: PTitle, _ m: PTitleModel) -> PSeason? {
        let n = resume(of: t)?.ref?.season ?? m.season
        return m.seasons.first { $0.number == n } ?? m.seasons.first
    }
    func seasonMenuLabel(_ t: PTitle) -> String {
        guard let m = store.loadedModel(t), let x = menuSeason(t, m) else { return "Scarica la stagione" }
        let name = x.number == 0 ? "gli speciali" : "la stagione \(x.number)"
        return seasonState(x) == .done ? "Elimina \(name)" : "Scarica \(name)"
    }
    func toggleMenuSeason(_ t: PTitle) {
        let m = store.model(for: t)
        Task { @MainActor in
            await m.ready(app: app)
            if let x = menuSeason(t, m) { toggleSeason(x, of: t) } else { say(m.errorMessage ?? "Nessuna puntata disponibile") }
        }
    }

    /// Download di questa piattaforma: un gruppo per film o per stagione, i più recenti per primi.
    var downloadGroups: [PDownloadGroup] {
        var out: [PDownloadGroup] = [], pos: [String: Int] = [:]
        for d in downloads.items.sorted(by: { $0.addedAt > $1.addedAt }) {
            let ref = store.ref(d.id)
            guard let t = store.find(ref.map { "series:\($0.seriesID)" } ?? d.id), store.belongs(t.id, to: id) else { continue }
            let key = "\(t.id)|\(ref?.season ?? 0)"
            if let i = pos[key] { out[i].items.append(PDownload(item: d, ref: ref)) } else {
                pos[key] = out.count
                out.append(PDownloadGroup(id: key, title: t, season: ref?.season, items: [PDownload(item: d, ref: ref)]))
            }
        }
        for i in out.indices { out[i].items.sort { ($0.ref?.number ?? 0) < ($1.ref?.number ?? 0) } }
        return out
    }
    /// Fa partire una puntata o un film scaricato, anche senza rete.
    func play(_ d: PDownload, of t: PTitle) {
        guard let url = downloads.localURL(for: d.id) else { say("Il download non è ancora pronto"); return }
        let m = store.model(for: t)
        if m.loaded, let e = m.episode(key: d.id) { play(e, of: t); return }
        guard !busy else { return }
        launch(PLauncher.file(d.id, url: url, of: t, app: app))
    }
}

struct PDownload: Identifiable {
    let item: DownloadItem
    let ref: EpRef?
    var id: String { item.id }
    /// "In download 20%", "In coda", "Scaricato"…
    var stateLabel: String {
        switch item.state {
        case .completed: return "Scaricato"
        case .downloading: return "In download \(Int(item.fractionCompleted * 100))%"
        case .queued: return "In coda"
        case .paused: return "In pausa"
        case .failed: return item.errorMessage ?? "Non riuscito"
        }
    }
}

struct PDownloadGroup: Identifiable {
    let id: String
    let title: PTitle
    /// nil per i film.
    let season: Int?
    var items: [PDownload]
    var bytes: Int64 { items.reduce(0) { $0 + max($1.item.receivedBytes, 0) } }
}

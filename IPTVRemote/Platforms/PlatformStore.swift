import SwiftUI
import Combine
import XtreamKit

// Dati condivisi fra la Home e tutte le piattaforme: titoli, «La mia lista» (= preferiti
// dell'app), «Continua a guardare» (= ripresa dell'app), voti, puntate già aperte o scaricate.

/// Di quale serie è una puntata: la ripresa e i download dell'app conoscono solo "ep:<id>".
struct EpRef: Codable, Equatable {
    var seriesID: String        // id del fornitore, senza prefisso
    var seriesName: String
    var season: Int
    var number: Int
    var name: String?
    var minutes: Int?
    var image: String?
    /// Chiave della puntata dopo ("ep:346"): finita questa, in «Continua» va lei.
    var next: String? = nil
}

/// Un titolo iniziato: film o serie (l'ultima puntata toccata).
struct PResume: Identifiable, Equatable {
    let title: PTitle
    /// Chiave di ripresa: "movie:12" oppure "ep:345".
    let key: String
    /// Puntata (nil per i film).
    let ref: EpRef?
    let seconds: Double
    let duration: Double
    let date: Date

    var id: String { title.id }
    /// 0...1 (0 = prossima puntata, non ancora iniziata).
    var fraction: Double { duration > 0 ? min(max(seconds / duration, 0), 1) : 0 }
    /// Minuti che mancano (nil se la durata non è nota).
    var minutesLeft: Int? {
        if duration > 0 { return max(1, Int((duration - seconds) / 60)) }
        return seconds < 5 ? ref?.minutes : nil
    }
    /// "restano 12 min", "S2 E3".
    var leftLabel: String { minutesLeft.map { "restano \($0) min" } ?? "da riprendere" }
    var episodeLabel: String? { ref.map { "S\($0.season) E\($0.number)" } }
}

@MainActor
final class PlatformStore: ObservableObject {
    static let shared = PlatformStore()

    @Published private(set) var platforms: [PlatformData] = []
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?
    /// Piattaforma aperta sopra le schede di Tecno (nil = Home).
    @Published private(set) var open: PlatformID? {
        didSet { if (oldValue == nil) != (open == nil) { OrientationLock.portraitOnly(open != nil) } }
    }
    /// Punto dello schermo da cui si ingrandisce la piattaforma (0...1).
    private(set) var openFrom: UnitPoint = .center
    private var openRoute: PRoute?
    /// La piattaforma aperta adesso (si registra da sé).
    weak var session: PlatformSession?
    /// Voti: 1 mi piace, -1 non fa per me, 2 lo adoro.
    @Published private(set) var likes: [String: Int] = [:]
    /// "Nascondi questo video": fino alla prossima apertura dell'app. Chiave "piattaforma|titolo".
    @Published private(set) var hidden: Set<String> = []

    private var index: [String: PTitle] = [:]
    private var owner: [String: PlatformID] = [:]
    /// Titoli delle cartelle nascoste o per adulti: fuori anche dalle file della Home.
    private var blocked: Set<String> = []
    private var details: [String: PTitleModel] = [:]
    private var detailOrder: [String] = []
    private var signature = ""
    /// Cambia ogni volta che i titoli vengono ricostruiti.
    private(set) var version = 0
    private var loadToken = UUID()

    private var refs: [String: EpRef] = [:]
    /// Serie tolte da «Continua a guardare», e quando: tornano se si guarda un'altra puntata.
    private var dismissed: [String: Date] = [:]
    private var listOrder: [String] = []
    /// Cresce quando cambiano `refs` o `dismissed`.
    private var notes = 0
    private var resumeCache: ResumeCache?

    private let defaults = UserDefaults.standard
    /// Account a cui appartengono i dati qui sopra: gli id del fornitore valgono solo per lui.
    private var scope: String?
    /// Il suo server: puntate viste e titoli tolti da «Continua» seguono la ripresa, che vale per il server.
    private var server: String?

    private init() {}

    private func enter(_ app: AppState) {
        let s = app.listScope
        guard s != scope else { return }
        reset()
        scope = s; server = app.resumeScope
        reloadSaved()
    }
    private func key(_ name: String) -> String { "pf.\(name).\(scope ?? "nessuno")" }
    private func serverKey(_ name: String) -> String { "pf.\(name).\(server ?? "nessuno")" }
    /// Voti, lista e puntate salvati per l'account attivo (anche dopo il ripristino di un backup).
    func reloadSaved() {
        guard scope != nil else { return }
        likes = (defaults.dictionary(forKey: key("likes")) as? [String: Int]) ?? [:]
        listOrder = defaults.stringArray(forKey: key("listOrder")) ?? []
        // Dopo un ripristino i collegamenti puntata-serie di questo telefono restano: il backup non li ha tutti.
        let saved: [String: EpRef] = Self.read(serverKey("episodes")) ?? [:]
        refs = saved.merging(refs) { old, _ in old }
        if refs.count != saved.count { Self.write(refs, serverKey("episodes")) }
        dismissed = Self.read(serverKey("dismissed")) ?? [:]
        notes += 1
    }

    // MARK: apertura

    /// Apre una piattaforma sopra Tecno; con `title` direttamente sulla scheda di quel titolo.
    func show(_ id: PlatformID, title: PTitle? = nil, route: PRoute? = nil, from: UnitPoint = .center) {
        openRoute = route ?? title.map { PRoute.title($0) }
        openFrom = from
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { open = id }
    }
    func close() {
        guard open != nil else { return }
        withAnimation(.easeIn(duration: 0.2)) { open = nil }
    }
    func takeOpenRoute() -> PRoute? { defer { openRoute = nil }; return openRoute }

    /// Dal lettore a una pagina della piattaforma, anche se il video era partito dalla Home.
    func leavePlayer(to route: PRoute, on id: PlatformID) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)     // il lettore finisce di chiudersi
            if open == id, let session, session.id == id {
                if session.path.last != route { session.push(route) }
            } else {
                show(id, route: route)
            }
        }
    }

    // MARK: catalogo

    /// Le liste dell'utente hanno almeno una cartella di piattaforma.
    var hasTitles: Bool { platforms.contains { !$0.titles.isEmpty } }
    func data(_ id: PlatformID) -> PlatformData? { platforms.first { $0.id == id } }
    func title(_ id: String) -> PTitle? { index[id] }

    /// Titoli ufficiali di una piattaforma che l'utente ha in una cartella generale: nella pagina di quella
    /// piattaforma riprendono, si salvano e si scaricano come gli altri. Il resto di Tecno li tratta come prima.
    private var adopted: [String: PTitle] = [:]
    private var adoptedBy: [PlatformID: Set<String>] = [:]
    func adopt(_ list: [PTitle], on p: PlatformID) {
        let new = list.filter { index[$0.id] == nil && adopted[$0.id] == nil }
        for t in new { adopted[t.id] = t }
        let ids = Set(list.map { $0.id })
        guard !new.isEmpty || !ids.isSubset(of: adoptedBy[p] ?? []) else { return }
        adoptedBy[p, default: []].formUnion(ids)
        notes += 1
    }
    /// Come `title`, compresi quelli delle cartelle generali.
    func find(_ id: String) -> PTitle? { index[id] ?? adopted[id] }
    func belongs(_ id: String, to p: PlatformID) -> Bool {
        adoptedBy[p]?.contains(id) == true || data(p)?.titles.contains { $0.id == id } == true
    }
    private func ids(of p: PlatformID) -> Set<String> { Set((data(p)?.titles ?? []).map { $0.id }).union(adoptedBy[p] ?? []) }
    /// La (prima) piattaforma che ha questo titolo.
    func platform(of id: String) -> PlatformID? { owner[id] }

    /// Prima le liste salvate sul telefono (subito), poi l'aggiornamento se sono vecchie.
    func load(app: AppState, force: Bool = false) async {
        guard app.phase == .loggedIn else { return }
        enter(app)        // altro account: mai i titoli di quello di prima
        let token = UUID()
        loadToken = token
        if platforms.isEmpty || (!hasTitles && errorMessage != nil) { loading = true }
        errorMessage = nil
        defer { if loadToken == token { loading = false } }
        var seriesError: Error?
        do {
            try await rebuild(app: app, token: token, force: force)
            guard loadToken == token else { return }
            // I canali per ultimi: servono solo alle dirette e alla guida.
            app.ensureEPG()
            guard !force else { return }
            if app.isM3U {
                // Film e canali salvati si vedono già: le serie arrivano appena pronte.
                if app.isStale(.series) {
                    do { _ = try await app.seriesCatalog(force: true) } catch { seriesError = error }
                    guard loadToken == token else { return }
                    try await rebuild(app: app, token: token, force: false)
                }
            } else {
                if app.isStale(.series) { _ = try? await app.seriesCatalog(force: true) }
                if app.isStale(.vod) { _ = try? await app.vod(force: true) }
            }
            // Liste M3U: una sola playlist, i canali portano con sé anche i film.
            if app.isStale(.live) { _ = try? await app.live(force: true) }
            guard loadToken == token else { return }
            try await rebuild(app: app, token: token, force: false)
            if loadToken == token, !hasTitles, let seriesError { errorMessage = errorText(seriesError) }
        } catch {
            if loadToken == token, !hasTitles { errorMessage = errorText(error) }
        }
    }

    private func rebuild(app: AppState, token: UUID, force: Bool) async throws {
        let scope = app.listScope
        let series: (cats: [XtreamCategory], items: [XtreamSeries])
        if app.isM3U {
            // Mai scaricate: non si fa aspettare chi ha già film e canali sul telefono (vedi `load`).
            let known = force || app.catalogUpdated[.series] != nil
            series = known ? ((try? await app.seriesCatalog(force: force)) ?? ([], [])) : ([], [])
        } else {
            series = try await app.seriesCatalog(force: force)
        }
        let movies = try await app.vod(force: force)
        // Senza canali le piattaforme funzionano lo stesso.
        let live = try? await app.live(force: force)
        guard loadToken == token, app.listScope == scope else { return }

        func skipped(_ cats: [XtreamCategory], _ kind: CatalogKind) -> Set<String> {
            // Le cartelle per adulti restano sempre fuori dalle piattaforme.
            app.excludedCategoryIDs(cats, kind: kind).union(cats.filter { app.isAdultCategory($0) }.map { $0.id })
        }
        var input = PlatformInput()
        input.seriesCats = series.cats; input.series = series.items
        input.movieCats = movies.cats; input.movies = movies.items
        input.skipSeries = skipped(series.cats, .series)
        input.skipMovies = skipped(movies.cats, .vod)
        if let live {
            input.liveCats = live.cats; input.live = live.items
            input.skipLive = skipped(live.cats, .live)
        }
        input.keep = app.favorites
        for (k, m) in app.resumeEntries {
            if m.kind == "movie" { input.keep.insert(k) } else if let r = refs[k] { input.keep.insert("series:\(r.seriesID)") }
        }
        let parts: [String] = [scope, "\(series.items.count)", "\(movies.items.count)", "\(live?.items.count ?? 0)",
                    stamp(app, .series), stamp(app, .vod), stamp(app, .live),
                    input.skipSeries.sorted().joined(separator: ","), input.skipMovies.sorted().joined(separator: ","),
                    input.skipLive.sorted().joined(separator: ",")]
        let sign = parts.joined(separator: "|")
        guard sign != signature || platforms.isEmpty else { return }
        let ready = input
        let built = await Task.detached(priority: .userInitiated) { () -> Built in
            let list = PlatformBuilder.build(ready)
            var index: [String: PTitle] = [:], owner: [String: PlatformID] = [:]
            for p in list { for t in p.titles where index[t.id] == nil { index[t.id] = t; owner[t.id] = p.id } }
            // Preferiti e puntate viste possono essere legati a un'altra copia della stessa serie.
            for p in list { for t in p.titles { for o in t.otherIDs where index["series:\(o)"] == nil { index["series:\(o)"] = t; owner["series:\(o)"] = p.id } } }
            var blocked = Set<String>()
            for s in ready.series where ready.skipSeries.contains(s.categoryId ?? "") { blocked.insert("series:\(s.seriesId)") }
            for m in ready.movies where ready.skipMovies.contains(m.categoryId ?? "") { blocked.insert("movie:\(m.streamId)") }
            return Built(list: list, index: index, owner: owner, blocked: blocked)
        }.value
        guard loadToken == token, app.listScope == scope else { return }
        signature = sign
        index = built.index; owner = built.owner; blocked = built.blocked
        adopted = [:]; adoptedBy = [:]       // la pagina aperta li ricerca nelle liste nuove
        version += 1
        // Possono esserci puntate nuove: alla prossima apertura le schede si richiedono, intanto restano quelle di ora.
        for (id, m) in details { m.expire(index[id]) }
        lastInput = ready; finder = nil
        platforms = built.list
    }

    private var lastInput: PlatformInput?
    private var finder: Task<PFinder, Never>?
    /// Tutti i film e le serie dell'utente per nome. Si prepara una volta sola, quando serve, lontano dallo schermo.
    func allTitles() async -> PFinder? {
        guard let lastInput else { return nil }
        let t = finder ?? Task.detached(priority: .utility) { PFinder(lastInput) }
        finder = t
        return await t.value
    }

    private struct Built: Sendable {
        let list: [PlatformData]
        let index: [String: PTitle]
        let owner: [String: PlatformID]
        let blocked: Set<String>
    }

    /// Le liste sono arrivate: solo da qui in poi si sa che cosa è nascosto.
    var ready: Bool { !signature.isEmpty }
    /// Titolo (o puntata, "ep:12") di una cartella nascosta o per adulti.
    func isBlocked(_ key: String) -> Bool {
        if let r = refs[key] { return blocked.contains("series:\(r.seriesID)") }
        // Una puntata di cui non si sa la serie non si può controllare: resta solo nella scheda Serie.
        return key.hasPrefix("ep:") || blocked.contains(key)
    }

    private func stamp(_ app: AppState, _ k: CatalogKind) -> String {
        app.catalogUpdated[k].map { String(Int($0.timeIntervalSince1970)) } ?? "-"
    }

    /// Cambio account o uscita: niente dati dell'account di prima.
    func reset() {
        loadToken = UUID(); lastInput = nil; finder = nil
        adopted = [:]; adoptedBy = [:]
        platforms = []; index = [:]; owner = [:]; blocked = []; details = [:]; detailOrder = []
        signature = ""; hidden = []; open = nil; openRoute = nil; errorMessage = nil; loading = false
        scope = nil; server = nil; likes = [:]; listOrder = []; refs = [:]; dismissed = [:]; resumeCache = nil
        notes += 1
    }

    /// La scheda, solo se è già stata scaricata.
    func loadedModel(_ t: PTitle) -> PTitleModel? { details[t.id].flatMap { $0.loaded ? $0 : nil } }

    /// Scheda di un titolo (stagioni, trama, immagini): si scarica una volta sola.
    func model(for t: PTitle) -> PTitleModel {
        if let m = details[t.id] { return m }
        let m = PTitleModel(title: t)
        details[t.id] = m
        detailOrder.append(t.id)
        if detailOrder.count > 40 { details[detailOrder.removeFirst()] = nil }
        return m
    }

    // MARK: La mia lista

    func inList(_ t: PTitle, app: AppState) -> Bool { t.rawIDs.contains { app.isFavorite(t.kind.rawValue, $0) } }

    /// true se dopo il tocco il titolo è nella lista.
    @discardableResult
    func toggleList(_ t: PTitle, app: AppState) -> Bool {
        let saved = t.rawIDs.filter { app.isFavorite(t.kind.rawValue, $0) }
        for id in saved.isEmpty ? [t.rawID] : saved { app.toggleFavorite(t.kind.rawValue, id) }
        listOrder.removeAll { $0 == t.id }
        let on = inList(t, app: app)
        if on { listOrder.insert(t.id, at: 0) }
        defaults.set(listOrder, forKey: key("listOrder"))
        objectWillChange.send()
        return on
    }

    /// Titoli salvati, l'ultimo aggiunto per primo. nil = di tutte le piattaforme.
    func list(app: AppState, platform: PlatformID? = nil) -> [PTitle] {
        let pos = Dictionary(listOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let own = platform.map { ids(of: $0) }
        return Set(app.favorites.compactMap { platform == nil ? index[$0] : find($0) })
            .filter { own?.contains($0.id) ?? true }
            .sorted { a, b in
                let x = pos[a.id] ?? Int.max, y = pos[b.id] ?? Int.max
                return x != y ? x < y : a.name < b.name
            }
    }

    /// Preferiti che non stanno in nessuna piattaforma (cartelle generali).
    func otherFavorites(app: AppState) async -> [PTitle] {
        guard ready else { return [] }
        let ids = app.favorites.filter { index[$0] == nil && !$0.hasPrefix("live:") && !blocked.contains($0) }
        guard !ids.isEmpty else { return [] }
        let series = (try? await app.seriesCatalog())?.items ?? []
        let movies = (try? await app.vod())?.items ?? []
        return await Task.detached(priority: .utility) { () -> [PTitle] in
            var out: [PTitle] = []
            for s in series where ids.contains("series:\(s.seriesId)") { out.append(PlatformBuilder.title(s)) }
            for m in movies where ids.contains("movie:\(m.streamId)") { out.append(PlatformBuilder.title(m)) }
            return out
        }.value
    }

    // MARK: voti e titoli nascosti

    func like(_ t: PTitle) -> Int { likes[t.id] ?? 0 }
    /// Un secondo tocco sullo stesso voto lo toglie.
    func setLike(_ t: PTitle, _ v: Int) {
        likes[t.id] = likes[t.id] == v ? nil : v
        defaults.set(likes, forKey: key("likes"))
    }
    func hide(_ t: PTitle, on p: PlatformID) { hidden.insert("\(p.rawValue)|\(t.id)") }
    func hiddenIDs(on p: PlatformID) -> Set<String> {
        let pre = "\(p.rawValue)|"
        return Set(hidden.filter { $0.hasPrefix(pre) }.map { String($0.dropFirst(pre.count)) })
    }

    // MARK: puntate

    func ref(_ key: String) -> EpRef? { refs[key] }
    /// Da chiamare quando una puntata parte o si scarica.
    func note(_ list: [(key: String, ref: EpRef)]) {
        if let app = AppState.current { enter(app) }
        var changed = false
        for (k, r) in list {
            var r = r
            if r.next == nil { r.next = refs[k]?.next }
            if refs[k] != r { refs[k] = r; changed = true }
        }
        guard changed else { return }
        notes += 1
        Self.write(refs, serverKey("episodes"))
    }

    /// Puntate note senza la successiva (portate qui da una versione di prima): ora si conosce.
    func link(_ all: [PEpisode], of t: PTitle) {
        var list: [(key: String, ref: EpRef)] = []
        for (i, e) in all.enumerated().dropLast() {
            guard var r = refs[e.key], r.next == nil else { continue }
            let after = all[i + 1]
            r.next = after.key
            list.append((key: e.key, ref: r))
            if refs[after.key] == nil { list.append((key: after.key, ref: PLauncher.ref(after, t))) }
        }
        if !list.isEmpty { note(list) }
    }

    // MARK: Continua a guardare

    private struct ResumeCache {
        let resumeVersion: Int, version: Int, notes: Int
        var list: [PResume] = []
        var byID: [String: PResume] = [:]
    }

    /// Si ricava tutto dalla ripresa dell'app, così vale anche per le puntate viste dalla scheda
    /// Serie o finite nel mini-lettore. Si rifà solo se è cambiato qualcosa.
    private func cache(_ app: AppState) -> ResumeCache {
        if let c = resumeCache, c.resumeVersion == app.resumeVersion, c.version == version, c.notes == notes { return c }
        var c = ResumeCache(resumeVersion: app.resumeVersion, version: version, notes: notes)
        var bySeries: [String: [(key: String, ref: EpRef, meta: ResumeMeta)]] = [:]
        for (k, m) in app.resumeEntries {
            if m.kind == "movie" {
                guard let t = find(k), app.resumePosition(k) >= 30, !app.isWatched(k) else { continue }
                c.byID[k] = PResume(title: t, key: k, ref: nil, seconds: m.seconds, duration: m.duration, date: m.updatedAt)
            } else if let r = refs[k], let t = find("series:\(r.seriesID)") {
                bySeries[t.id, default: []].append((key: k, ref: r, meta: m))
            }
        }
        for (id, list) in bySeries {
            guard let t = find(id) else { continue }
            c.byID[id] = pick(t, list.sorted { $0.meta.updatedAt > $1.meta.updatedAt }, app)
        }
        c.list = c.byID.values
            .filter { r in dismissed[r.id].map { r.date > $0 } ?? true }
            .sorted { $0.date > $1.date }
        resumeCache = c
        return c
    }

    /// L'ultima puntata toccata: se è a metà lei, se è finita la prima non vista dopo.
    /// Una aperta per meno di 30 secondi non conta: decide quella prima.
    private func pick(_ t: PTitle, _ list: [(key: String, ref: EpRef, meta: ResumeMeta)], _ app: AppState) -> PResume? {
        for e in list {
            if app.isWatched(e.key) {
                var ref = e.ref, seen: Set<String> = [e.key]
                while let k = ref.next, let r = refs[k], seen.insert(k).inserted {
                    if !app.isWatched(k) {
                        let pos = app.resumePosition(k)
                        return PResume(title: t, key: k, ref: r, seconds: pos,
                                       duration: pos > 0 ? (app.resumeInfo(k)?.duration ?? 0) : 0, date: e.meta.updatedAt)
                    }
                    ref = r
                }
                return nil      // era l'ultima
            }
            if app.resumePosition(e.key) >= 30 {
                return PResume(title: t, key: e.key, ref: e.ref, seconds: e.meta.seconds, duration: e.meta.duration, date: e.meta.updatedAt)
            }
        }
        return nil
    }

    /// Titoli iniziati, dal più recente, uno per serie. nil = di tutte le piattaforme.
    func resumes(app: AppState, platform: PlatformID? = nil) -> [PResume] {
        let all = cache(app).list
        guard let platform else { return Array(all.filter { index[$0.id] != nil }.prefix(30)) }
        let own = ids(of: platform)
        return Array(all.filter { own.contains($0.id) }.prefix(30))
    }
    /// Anche se il titolo è stato tolto da «Continua a guardare»: la sua scheda riprende lo stesso.
    func resume(of t: PTitle, app: AppState) -> PResume? { cache(app).byID[t.id] }

    func removeResume(_ r: PResume, app: AppState) {
        if r.title.isSeries {
            dismissed[r.id] = Date()
            notes += 1
            Self.write(dismissed, serverKey("dismissed"))
            objectWillChange.send()
        } else {
            app.forgetResume(r.key)
        }
    }

    /// Lettore chiuso: le file si aggiornano.
    func playerClosed(_ p: PPlay, app: AppState) { objectWillChange.send() }

    /// Prima puntata scaricata (e non vista) di una serie, per quando la rete manca.
    func firstDownloaded(of t: PTitle, app: AppState) -> String? {
        let keys: [String] = refs
            .filter { t.rawIDs.contains($0.value.seriesID) && DownloadManager.shared.localURL(for: $0.key) != nil }
            .sorted { a, b in (a.value.season, a.value.number) < (b.value.season, b.value.number) }
            .map { $0.key }
        return keys.first { !app.isWatched($0) } ?? keys.first
    }

    // MARK: salvataggio

    private static func read<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func write<T: Encodable>(_ v: T, _ key: String) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }
}

// MARK: - scheda di un titolo

struct PEpisode: Identifiable, Equatable {
    let id: String
    let season: Int
    let number: Int
    let name: String
    let plot: String?
    let image: String?
    let minutes: Int?
    /// Data di uscita, "2024-03-12".
    let date: String?
    let raw: XtreamEpisode
    var key: String { "ep:\(id)" }
    static func == (a: PEpisode, b: PEpisode) -> Bool { a.id == b.id }

    /// "12 marzo 2024" (nil se la data non è leggibile).
    var dateLabel: String? {
        guard let date, let d = Self.inFmt.date(from: String(date.prefix(10))) else { return nil }
        return Self.outFmt.string(from: d)
    }
    private static let inFmt: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    private static let outFmt: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "it_IT"); f.dateFormat = "d MMMM yyyy"; return f
    }()
}

struct PSeason: Identifiable, Equatable {
    let number: Int
    let episodes: [PEpisode]
    var id: Int { number }
    var label: String { number == 0 ? "Speciali" : "Stagione \(number)" }
}

/// Stagioni, trama, regia e immagini di un titolo, dal server.
@MainActor
final class PTitleModel: ObservableObject {
    @Published private(set) var title: PTitle
    @Published private(set) var info: XtreamMediaDetails?
    @Published private(set) var seasons: [PSeason] = [] {
        didSet {
            allEpisodes = seasons.flatMap { $0.episodes }
            byKey = Dictionary(allEpisodes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }
    private(set) var allEpisodes: [PEpisode] = []
    private var byKey: [String: PEpisode] = [:]
    /// Stagione mostrata nella scheda.
    @Published var season = 1
    @Published private(set) var loading = false
    @Published private(set) var loaded = false
    @Published private(set) var errorMessage: String?
    private(set) var movieExt: String?
    private var task: Task<Void, Never>?
    /// Le liste sono cambiate: la prossima `load` richiede la scheda senza far sparire quella che c'è.
    private var stale = false
    var outdated: Bool { loaded && stale }
    func expire(_ new: PTitle?) {
        if let new {
            title = new
            if let e = new.movie?.containerExtension, !e.isEmpty { movieExt = e }
        }
        if loaded { stale = true }
    }
    /// Come `load`, ma se una scheda c'è già aspetta quella nuova al massimo 3 secondi, poi vale quella di prima.
    func ready(app: AppState) async {
        if title.real != nil { return }
        guard loaded else { await load(app: app); return }
        guard stale else { return }
        Task { @MainActor in await load(app: app) }
        var tries = 0
        while tries < 30, stale, tries < 2 || task != nil, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
            tries += 1
        }
    }

    init(title: PTitle) { self.title = title; movieExt = title.movie?.containerExtension }

    var plot: String? { PText.clean(info?.plot) ?? title.plot }
    var cast: String? { PText.clean(info?.cast) ?? title.cast }
    var director: String? { PText.clean(info?.director) ?? title.director }
    var genres: [String] { let g = PText.genres(info?.genre); return g.isEmpty ? title.genres : g }
    var year: String? { info?.year ?? title.year }
    var rating: Double { info?.rating ?? title.rating }
    var backdrop: String? { info?.backdrops.first ?? title.backdrop }
    var poster: String? { title.poster ?? PText.clean(info?.cover) }
    var trailer: URL? { info?.trailerURL }
    /// Film: durata; serie: durata media di una puntata.
    var minutes: Int? { info?.durationSecs.map { max(1, $0 / 60) } }

    /// Puntate della stagione scelta.
    var episodes: [PEpisode] { seasons.first { $0.number == season }?.episodes ?? [] }
    func episode(key: String) -> PEpisode? { byKey[key] }

    /// Si può chiamare quante volte si vuole: una sola richiesta per volta.
    func load(app: AppState, force: Bool = false) async {
        // Titolo ufficiale: il server dell'utente non lo conosce, la sua scheda la dà `RealNews`.
        if title.real != nil { return }
        if loaded && !force && !stale { return }
        let quiet = loaded && !force
        if let task { await task.value; return }
        guard let client = app.client else { if !quiet { errorMessage = "Non sei collegato" }; return }
        // I film delle liste M3U senza pannello non hanno schede da chiedere: basta quello che c'è già.
        if !title.isSeries, !client.hasMovieInfo(streamId: title.rawID) { loaded = true; stale = false; return }
        let t = Task { @MainActor in
            if !quiet { loading = true; errorMessage = nil }
            defer { if !quiet { loading = false }; task = nil }
            do {
                var incomplete = false
                if title.isSeries {
                    // Le altre copie della serie insieme alla principale: a volte ognuna ha stagioni diverse.
                    let copies = title.otherIDs.map { (id: $0, whole: false) } + title.elsewhere.map { (id: $0, whole: true) }
                    let more = copies.map { c in Task { try? await client.seriesInfo(seriesId: c.id) } }
                    let i = try await client.seriesInfo(seriesId: title.rawID)
                    var fresh = Self.seasons(i), missing = false
                    for (n, x) in more.enumerated() {
                        guard let info = await x.value else { missing = true; continue }
                        fresh = Self.merge(fresh, Self.seasons(info), wholeSeasons: copies[n].whole)
                    }
                    // Una copia non ha risposto: le stagioni che si vedevano già restano.
                    if missing { fresh = Self.merge(fresh, seasons, wholeSeasons: false) }
                    incomplete = missing
                    // Risposta vuota (server carico): meglio la scheda di prima, si riprova alla prossima apertura.
                    info = i.details ?? info
                    if fresh.isEmpty {
                        if !quiet { errorMessage = "Nessuna puntata disponibile" }
                        return
                    }
                    seasons = fresh
                    PlatformStore.shared.link(allEpisodes, of: title)
                    let start = PlatformStore.shared.resume(of: title, app: app)?.ref?.season
                    if !seasons.contains(where: { $0.number == season }) || !loaded {
                        let first = seasons.first(where: { $0.number > 0 }) ?? seasons.first
                        let resumed = seasons.first(where: { $0.number == start })
                        season = (resumed ?? first)?.number ?? 1
                    }
                } else {
                    let i = try await client.vodInfo(streamId: title.rawID)
                    info = i.details ?? info
                    movieExt = i.containerExtension ?? movieExt
                }
                // Incompleta: alla prossima apertura si riprova da sola, senza far sparire quello che c'è.
                loaded = true; stale = incomplete
            } catch {
                if !quiet { errorMessage = errorText(error) }
            }
        }
        task = t
        await t.value
    }

    /// Aggiunge a `a` le puntate di `b` che non ha (con `wholeSeasons` solo le stagioni che mancano del tutto).
    private static func merge(_ a: [PSeason], _ b: [PSeason], wholeSeasons: Bool) -> [PSeason] {
        var by = Dictionary(a.map { ($0.number, $0.episodes) }, uniquingKeysWith: { x, _ in x })
        for s in b {
            guard let have = by[s.number] else { by[s.number] = s.episodes; continue }
            if wholeSeasons { continue }
            let numbers = Set(have.map { $0.number })
            let new = s.episodes.filter { !numbers.contains($0.number) }
            if !new.isEmpty { by[s.number] = (have + new).sorted { $0.number < $1.number } }
        }
        return by.keys.sorted().map { PSeason(number: $0, episodes: by[$0] ?? []) }
    }

    private static func seasons(_ info: XtreamSeriesInfo) -> [PSeason] {
        info.episodesBySeason.keys.sorted().compactMap { n in
            let eps = (info.episodesBySeason[n] ?? [])
                .sorted { ($0.episodeNum ?? 0) < ($1.episodeNum ?? 0) }
                .enumerated()
                .map { i, e -> PEpisode in
                    let num = e.episodeNum ?? (i + 1)
                    return PEpisode(id: e.id, season: n, number: num, name: PText.episode(e.title) ?? "Episodio \(num)",
                                    plot: PText.clean(e.plot), image: PText.clean(e.image),
                                    minutes: e.durationSecs.flatMap { $0 >= 60 ? $0 / 60 : nil }, date: PText.clean(e.releaseDate), raw: e)
                }
            return eps.isEmpty ? nil : PSeason(number: n, episodes: eps)
        }
    }
}

// MARK: - avvio del lettore

/// Tutto quello che serve per aprire PlayerView da una piattaforma.
struct PPlay: Identifiable {
    let id = UUID()
    var url: URL
    /// Titolo del film, della puntata ("S1 E3 · Titolo") o del canale.
    var name: String
    /// Nome della serie (riga grande nei comandi delle piattaforme).
    var heading: String?
    var title: PTitle?
    var resumeKey: String?
    var channels: [XtreamLiveStream] = []
    var channelIndex = 0
    var live = false
    var episodes: [EpisodeQueueItem] = []
    var episodeIndex = 0
}

@MainActor
enum PLauncher {
    static func movie(_ t: PTitle, app: AppState, model: PTitleModel) -> PPlay? {
        let ext = model.movieExt ?? t.movie?.containerExtension
        guard let url = DownloadManager.shared.localURL(for: t.id) ?? app.client?.movieURL(streamId: t.rawID, ext: ext) else { return nil }
        begin(t.id, app: app)
        app.noteWatching(t.id, title: t.name, poster: t.poster, kind: "movie", ext: ext)
        subtitles(t, model)
        return PPlay(url: url, name: t.name, title: t, resumeKey: t.id)
    }

    private static func subtitles(_ t: PTitle, _ model: PTitleModel) {
        let tmdb = model.info?.tmdbId.flatMap { ($0.isEmpty || $0 == "0") ? nil : $0 }
        SubtitleContextStore.shared.set(SubtitleSearchContext(title: t.name, year: model.year, tmdbId: tmdb), for: t.id)
    }

    /// Già visto: riparte dall'inizio e non dai titoli di coda. La spunta "visto" resta.
    static func begin(_ key: String, app: AppState) {
        if app.isWatched(key) { app.markWatched(key, duration: 0) }
    }

    /// Bisogna aspettare la scheda dal server prima di partire?
    static func mustWait(_ t: PTitle) -> Bool {
        let m = PlatformStore.shared.model(for: t)
        if m.loaded { return m.outdated && t.isSeries }
        return t.isSeries || ((m.movieExt ?? "").isEmpty && DownloadManager.shared.localURL(for: t.id) == nil)
    }

    /// Prepara il video. `episode` nil = quella da riprendere, altrimenti la prima.
    /// Un file già scaricato parte anche senza rete.
    static func prepare(_ t: PTitle, episode: PEpisode? = nil, fromStart: Bool = false, app: AppState) async -> PPlay? {
        let m = PlatformStore.shared.model(for: t)
        let local = localKey(t, episode: episode, app: app)
        if m.outdated {
            // Serie: forse c'è una puntata nuova. Film: il formato è già quello della lista nuova.
            if t.isSeries { await m.ready(app: app) } else { Task { @MainActor in await m.load(app: app) } }
        }
        if !m.loaded {
            if !mustWait(t) {
                // Film: il formato è già noto, la scheda può arrivare dopo.
                Task { @MainActor in
                    await m.load(app: app)
                    if m.loaded { subtitles(t, m) }
                }
            } else if local != nil {
                // C'è il file: alla scheda si dà poco tempo.
                let loading = Task { @MainActor in await m.load(app: app) }
                var waited = 0
                while waited < 25, !m.loaded, m.errorMessage == nil || waited < 3, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    waited += 1
                }
                _ = loading
            } else {
                await m.load(app: app)
            }
        }
        if Task.isCancelled { return nil }
        if !t.isSeries {
            if fromStart { app.forgetResume(t.id) }
            return movie(t, app: app, model: m)
        }
        if let e = episode ?? target(t, app: app, model: m), m.episode(key: e.key) != nil {
            if fromStart { app.forgetResume(e.key) }
            return self.episode(e, of: t, app: app, model: m)
        }
        guard let local, let url = DownloadManager.shared.localURL(for: local) else { return nil }
        if fromStart { app.forgetResume(local) }
        return file(local, url: url, of: t, app: app)
    }

    /// Una puntata (o un film) scaricata, da sola.
    static func file(_ key: String, url: URL, of t: PTitle, app: AppState) -> PPlay {
        let ref = PlatformStore.shared.ref(key)
        let label: String? = ref.map { "S\($0.season) E\($0.number)" }
        let name = PFmt.join([label, ref?.name ?? t.name], " · ")
        begin(key, app: app)
        app.noteWatching(key, title: t.isSeries ? PFmt.join([t.name, ref?.name], " · ") : t.name, poster: t.poster,
                         kind: t.isSeries ? "ep" : "movie", ext: url.pathExtension)
        return PPlay(url: url, name: name, heading: t.isSeries ? t.name : nil, title: t, resumeKey: key)
    }

    private static func localKey(_ t: PTitle, episode: PEpisode?, app: AppState) -> String? {
        let store = PlatformStore.shared
        let key: String?
        if let episode { key = episode.key }
        else if !t.isSeries { key = t.id }
        else { key = store.resume(of: t, app: app)?.key ?? store.firstDownloaded(of: t, app: app) }
        return key.flatMap { DownloadManager.shared.localURL(for: $0) == nil ? nil : $0 }
    }

    /// Una puntata, con tutte le altre della serie in coda (la successiva parte da sola).
    static func episode(_ ep: PEpisode, of t: PTitle, app: AppState, model: PTitleModel) -> PPlay? {
        let clean = OpenSubtitlesService.cleanTitle(t.name)
        let tmdb = model.info?.tmdbId.flatMap { ($0.isEmpty || $0 == "0") ? nil : $0 }
        let all = model.allEpisodes
        let queue: [EpisodeQueueItem] = all.enumerated().compactMap { i, e -> EpisodeQueueItem? in
            guard let url = DownloadManager.shared.localURL(for: e.key) ?? app.client?.playbackURL(episode: e.raw) else { return nil }
            SubtitleContextStore.shared.set(
                SubtitleSearchContext(title: clean.title, year: clean.year, parentTmdbId: tmdb, season: e.season, episode: e.number),
                for: e.key)
            let after: PEpisode? = i + 1 < all.count ? all[i + 1] : nil
            return EpisodeQueueItem(id: e.id, title: "S\(e.season) E\(e.number) · \(e.name)", url: url, resumeKey: e.key) {
                // Anche la puntata dopo: se questa finisce, è lei che va in «Continua a guardare».
                var list = [(key: e.key, ref: ref(e, t, next: after?.key))]
                if let after { list.append((key: after.key, ref: ref(after, t))) }
                PlatformStore.shared.note(list)
                begin(e.key, app: app)
                app.noteWatching(e.key, title: "\(t.name) · \(e.name)", poster: t.poster, kind: "ep", ext: e.raw.containerExtension)
            }
        }
        guard let i = queue.firstIndex(where: { $0.id == ep.id }) else { return nil }
        queue[i].onStart()
        return PPlay(url: queue[i].url, name: queue[i].title, heading: t.name, title: t, resumeKey: queue[i].resumeKey,
                     episodes: queue, episodeIndex: i)
    }

    static func ref(_ e: PEpisode, _ t: PTitle, next: String? = nil) -> EpRef {
        EpRef(seriesID: t.rawID, seriesName: t.name, season: e.season, number: e.number, name: e.name, minutes: e.minutes,
              image: e.image, next: next)
    }

    static func channel(_ c: PChannel, in list: [PChannel], app: AppState, variant: Int = 0) -> PPlay? {
        let all = list.isEmpty ? [c] : list
        let i = all.firstIndex(of: c) ?? 0
        var streams = all.map { $0.stream }
        if variant < c.variants.count { streams[i] = c.variants[variant] }
        guard let url = app.client?.playbackURL(live: streams[i]) else { return nil }
        app.noteRecentChannel(streams[i].streamId)
        return PPlay(url: url, name: c.name, channels: streams, channelIndex: i, live: true)
    }

    /// Quale puntata far partire: quella lasciata a metà (o la successiva), altrimenti la prima.
    static func target(_ t: PTitle, app: AppState, model: PTitleModel) -> PEpisode? {
        if let r = PlatformStore.shared.resume(of: t, app: app) {
            if let e = model.episode(key: r.key) { return e }
            // Iniziata da un'altra copia della stessa serie: vale la stessa puntata di questa.
            if let x = r.ref, let e = model.allEpisodes.first(where: { $0.season == x.season && $0.number == x.number }) { return e }
        }
        return model.seasons.first { $0.number > 0 }?.episodes.first ?? model.allEpisodes.first
    }
}

import Foundation
import SwiftUI
import CryptoKit
import XtreamKit

/// Le tre liste del catalogo, salvate su disco e aggiornate separatamente.
enum CatalogKind: String, CaseIterable, Identifiable {
    case live, vod, series
    var id: String { rawValue }
    var title: String {
        switch self { case .live: return "Canali"; case .vod: return "Film"; case .series: return "Serie" }
    }
    var catsAction: String {
        switch self {
        case .live: return "get_live_categories"
        case .vod: return "get_vod_categories"
        case .series: return "get_series_categories"
        }
    }
    var itemsAction: String {
        switch self {
        case .live: return "get_live_streams"
        case .vod: return "get_vod_streams"
        case .series: return "get_series"
        }
    }
}

/// Stato globale: account, sessione, preferiti, ripresa visione e cache del catalogo.
@MainActor
final class AppState: ObservableObject {

    enum Phase: Equatable { case loggedOut, loggingIn, loggedIn }

    @Published private(set) var phase: Phase = .loggedOut
    @Published private(set) var account: XtreamAccount?
    @Published private(set) var userInfo: XtreamUserInfo?
    @Published var loginError: String?

    @Published private(set) var favorites: Set<String> = []
    @Published var preferredFormat: XtreamStreamFormat = .m3u8 {
        didSet { persistFormat(); rebuildClient() }
    }

    private(set) var client: XtreamClient?
    private var resume: [String: Double] = [:]

    // Cache del catalogo (riempite una volta, condivise fra Live/Film/Serie/Cerca).
    private var liveCache: (cats: [XtreamCategory], items: [XtreamLiveStream])?
    private var vodCache: (cats: [XtreamCategory], items: [XtreamVODStream])?
    private var seriesCache: (cats: [XtreamCategory], items: [XtreamSeries])?

    // Stato degli aggiornamenti della playlist (mostrato nelle liste e in Impostazioni).
    @Published private(set) var catalogUpdated: [CatalogKind: Date] = [:]
    @Published private(set) var refreshing: Set<CatalogKind> = []
    @Published private(set) var refreshFailed: Set<CatalogKind> = []
    /// Ogni quante ore aggiornare da sola la playlist: 0 = a ogni avvio, -1 = solo a mano.
    @Published var autoRefreshHours: Int = 12 {
        didSet { defaults.set(autoRefreshHours, forKey: "autoRefreshHours") }
    }
    private var refreshedThisLaunch: Set<CatalogKind> = []
    private var inflight: [CatalogKind: Task<Void, Error>] = [:]

    private let defaults = UserDefaults.standard

    init() {
        loadPersisted()
        if let data = Keychain.load(),
           let acc = try? JSONDecoder().decode(XtreamAccount.self, from: data) {
            account = acc
            client = XtreamClient(account: acc, liveFormat: preferredFormat)
            loadCatalogDates()
            Task { await resumeLogin() }
        }
    }

    // MARK: - login

    func login(server: String, username: String, password: String) async {
        let acc = XtreamAccount(server: server.trimmingCharacters(in: .whitespacesAndNewlines),
                                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                password: password)
        let c = XtreamClient(account: acc, liveFormat: preferredFormat)
        phase = .loggingIn; loginError = nil
        do {
            let resp = try await c.login()
            account = acc; client = c; userInfo = resp.userInfo
            if let data = try? JSONEncoder().encode(acc) { Keychain.save(data) }
            resetCaches()
            loadCatalogDates()
            phase = .loggedIn
        } catch {
            loginError = errorText(error)
            phase = .loggedOut
        }
    }

    private func resumeLogin() async {
        guard let c = client else { return }
        phase = .loggingIn
        do {
            userInfo = try await c.login().userInfo
            phase = .loggedIn
        } catch XtreamError.notAuthenticated {
            loginError = errorText(XtreamError.notAuthenticated)
            phase = .loggedOut
        } catch let XtreamError.subscription(s) {
            loginError = errorText(XtreamError.subscription(s))
            phase = .loggedOut
        } catch {
            // Senza rete o server giù: entra lo stesso, così le liste salvate e i
            // film scaricati restano utilizzabili offline.
            phase = .loggedIn
        }
    }

    func logout() {
        if let dir = catalogDir { try? FileManager.default.removeItem(at: dir) }
        Keychain.delete()
        account = nil; client = nil; userInfo = nil; loginError = nil
        resetCaches()
        phase = .loggedOut
    }

    private func rebuildClient() {
        guard let acc = account else { return }
        // Il formato cambia solo le URL di riproduzione: le liste restano valide.
        client = XtreamClient(account: acc, liveFormat: preferredFormat)
    }

    // MARK: - catalogo: memoria -> disco -> rete

    /// `force == false`: restituisce subito la copia in memoria o quella salvata sul
    /// telefono (apertura istantanea). `force == true`: riscarica dal server.
    func live(force: Bool = false) async throws -> (cats: [XtreamCategory], items: [XtreamLiveStream]) {
        if !force {
            if let c = liveCache { return c }
            if let d: (cats: [XtreamCategory], items: [XtreamLiveStream]) = await diskLoad(.live) {
                liveCache = d; return d
            }
        }
        try await refresh(.live)
        guard let c = liveCache else { throw XtreamError.notAuthenticated }
        return c
    }

    func vod(force: Bool = false) async throws -> (cats: [XtreamCategory], items: [XtreamVODStream]) {
        if !force {
            if let c = vodCache { return c }
            if let d: (cats: [XtreamCategory], items: [XtreamVODStream]) = await diskLoad(.vod) {
                vodCache = d; return d
            }
        }
        try await refresh(.vod)
        guard let c = vodCache else { throw XtreamError.notAuthenticated }
        return c
    }

    func seriesCatalog(force: Bool = false) async throws -> (cats: [XtreamCategory], items: [XtreamSeries]) {
        if !force {
            if let c = seriesCache { return c }
            if let d: (cats: [XtreamCategory], items: [XtreamSeries]) = await diskLoad(.series) {
                seriesCache = d; return d
            }
        }
        try await refresh(.series)
        guard let c = seriesCache else { throw XtreamError.notAuthenticated }
        return c
    }

    /// Aggiorna tutte e tre le liste (Impostazioni → "Aggiorna adesso").
    func refreshAll() async {
        _ = try? await live(force: true)
        _ = try? await vod(force: true)
        _ = try? await seriesCatalog(force: true)
    }

    /// Vero se la lista va aggiornata secondo la preferenza "Aggiornamento automatico".
    func isStale(_ kind: CatalogKind) -> Bool {
        switch autoRefreshHours {
        case ..<0: return catalogUpdated[kind] == nil
        case 0: return !refreshedThisLaunch.contains(kind)
        default:
            guard let d = catalogUpdated[kind] else { return true }
            return Date().timeIntervalSince(d) > Double(autoRefreshHours) * 3600
        }
    }

    /// Un solo download per lista alla volta, anche se lo chiedono più schede.
    private func refresh(_ kind: CatalogKind) async throws {
        if let t = inflight[kind] { return try await t.value }
        let t = Task { @MainActor [weak self] in
            guard let self else { return }
            switch kind {
            case .live:
                let r: (cats: [XtreamCategory], items: [XtreamLiveStream]) = try await self.networkLoad(.live)
                self.liveCache = r
            case .vod:
                let r: (cats: [XtreamCategory], items: [XtreamVODStream]) = try await self.networkLoad(.vod)
                self.vodCache = r
            case .series:
                let r: (cats: [XtreamCategory], items: [XtreamSeries]) = try await self.networkLoad(.series)
                self.seriesCache = r
            }
        }
        inflight[kind] = t
        defer { inflight[kind] = nil }
        try await t.value
    }

    private func networkLoad<C: Decodable & Sendable, I: Decodable & Sendable>(_ kind: CatalogKind) async throws -> (cats: [C], items: [I]) {
        guard let cl = client else { throw XtreamError.notAuthenticated }
        refreshing.insert(kind)
        defer { refreshing.remove(kind) }
        do {
            async let a = cl.rawData(action: kind.catsAction)
            async let b = cl.rawData(action: kind.itemsAction)
            let catsData = try await a
            let itemsData = try await b
            let dir = catalogDir
            // Decodifica e salvataggio fuori dal main thread: le liste VOD possono pesare decine di MB.
            let r = try await Task.detached(priority: .userInitiated) { () throws -> (cats: [C], items: [I]) in
                let cats: [C], items: [I]
                do {
                    cats = try JSONDecoder().decode([C].self, from: catsData)
                    items = try JSONDecoder().decode([I].self, from: itemsData)
                } catch { throw XtreamError.decoding(error) }
                if let dir {
                    let fm = FileManager.default
                    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? catsData.write(to: dir.appendingPathComponent("\(kind.rawValue)_cats.json"), options: .atomic)
                    try? itemsData.write(to: dir.appendingPathComponent("\(kind.rawValue)_items.json"), options: .atomic)
                }
                return (cats, items)
            }.value
            catalogUpdated[kind] = Date()
            refreshedThisLaunch.insert(kind)
            refreshFailed.remove(kind)
            return r
        } catch {
            refreshFailed.insert(kind)
            throw error
        }
    }

    private func diskLoad<C: Decodable & Sendable, I: Decodable & Sendable>(_ kind: CatalogKind) async -> (cats: [C], items: [I])? {
        guard let dir = catalogDir else { return nil }
        let r = await Task.detached(priority: .userInitiated) { () -> (cats: [C], items: [I])? in
            guard let cd = try? Data(contentsOf: dir.appendingPathComponent("\(kind.rawValue)_cats.json")),
                  let id = try? Data(contentsOf: dir.appendingPathComponent("\(kind.rawValue)_items.json")),
                  let cats = try? JSONDecoder().decode([C].self, from: cd),
                  let items = try? JSONDecoder().decode([I].self, from: id),
                  !items.isEmpty
            else { return nil }
            return (cats, items)
        }.value
        if r != nil, catalogUpdated[kind] == nil { catalogUpdated[kind] = fileDate(kind) }
        return r
    }

    /// Cartella della cache per QUESTO account (server+utente, senza password).
    private var catalogDir: URL? {
        guard let acc = account else { return nil }
        let raw = Data("\(acc.server.lowercased())|\(acc.username)".utf8)
        let key = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined().prefix(16)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Catalog/\(key)", isDirectory: true)
    }

    private func fileDate(_ kind: CatalogKind) -> Date? {
        guard let dir = catalogDir else { return nil }
        let f = dir.appendingPathComponent("\(kind.rawValue)_items.json")
        return (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date
    }

    private func loadCatalogDates() {
        catalogUpdated = [:]
        for k in CatalogKind.allCases { if let d = fileDate(k) { catalogUpdated[k] = d } }
    }

    private func resetCaches() {
        liveCache = nil; vodCache = nil; seriesCache = nil
        refreshedThisLaunch = []; refreshFailed = []
    }

    // MARK: - preferiti

    func favKey(_ kind: String, _ id: String) -> String { "\(kind):\(id)" }
    func isFavorite(_ kind: String, _ id: String) -> Bool { favorites.contains(favKey(kind, id)) }
    func toggleFavorite(_ kind: String, _ id: String) {
        let k = favKey(kind, id)
        if favorites.contains(k) { favorites.remove(k) } else { favorites.insert(k) }
        defaults.set(Array(favorites), forKey: "favorites")
    }

    // MARK: - ripresa visione (secondi)

    func resumePosition(_ id: String) -> Double { resume[id] ?? 0 }
    func setResume(_ id: String, seconds: Double) {
        if seconds < 5 { resume[id] = nil } else { resume[id] = seconds }
        defaults.set(resume, forKey: "resume")
    }

    // MARK: - persistenza

    private func loadPersisted() {
        if defaults.object(forKey: "autoRefreshHours") != nil {
            autoRefreshHours = defaults.integer(forKey: "autoRefreshHours")
        }
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        resume = (defaults.dictionary(forKey: "resume") as? [String: Double]) ?? [:]
        if let f = defaults.string(forKey: "liveFormat"), let fmt = XtreamStreamFormat(rawValue: f) {
            preferredFormat = fmt
        }
    }
    private func persistFormat() { defaults.set(preferredFormat.rawValue, forKey: "liveFormat") }
}

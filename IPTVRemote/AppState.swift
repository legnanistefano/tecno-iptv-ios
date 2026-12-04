import Foundation
import SwiftUI
import XtreamKit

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

    private let defaults = UserDefaults.standard

    init() {
        loadPersisted()
        if let data = Keychain.load(),
           let acc = try? JSONDecoder().decode(XtreamAccount.self, from: data) {
            account = acc
            client = XtreamClient(account: acc, liveFormat: preferredFormat)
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
        } catch {
            loginError = errorText(error)
            phase = .loggedOut
        }
    }

    func logout() {
        Keychain.delete()
        account = nil; client = nil; userInfo = nil; loginError = nil
        resetCaches()
        phase = .loggedOut
    }

    private func rebuildClient() {
        guard let acc = account else { return }
        client = XtreamClient(account: acc, liveFormat: preferredFormat)
        resetCaches()
    }

    // MARK: - catalogo (load-once)

    func live() async throws -> (cats: [XtreamCategory], items: [XtreamLiveStream]) {
        if let c = liveCache { return c }
        guard let cl = client else { throw XtreamError.notAuthenticated }
        async let a = cl.liveCategories()
        async let b = cl.liveStreams()
        let r = (try await a, try await b)
        liveCache = r; return r
    }

    func vod() async throws -> (cats: [XtreamCategory], items: [XtreamVODStream]) {
        if let c = vodCache { return c }
        guard let cl = client else { throw XtreamError.notAuthenticated }
        async let a = cl.vodCategories()
        async let b = cl.vodStreams()
        let r = (try await a, try await b)
        vodCache = r; return r
    }

    func seriesCatalog() async throws -> (cats: [XtreamCategory], items: [XtreamSeries]) {
        if let c = seriesCache { return c }
        guard let cl = client else { throw XtreamError.notAuthenticated }
        async let a = cl.seriesCategories()
        async let b = cl.series()
        let r = (try await a, try await b)
        seriesCache = r; return r
    }

    private func resetCaches() { liveCache = nil; vodCache = nil; seriesCache = nil }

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
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        resume = (defaults.dictionary(forKey: "resume") as? [String: Double]) ?? [:]
        if let f = defaults.string(forKey: "liveFormat"), let fmt = XtreamStreamFormat(rawValue: f) {
            preferredFormat = fmt
        }
    }
    private func persistFormat() { defaults.set(preferredFormat.rawValue, forKey: "liveFormat") }
}

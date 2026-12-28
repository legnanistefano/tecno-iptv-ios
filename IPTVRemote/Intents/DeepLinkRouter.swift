import Foundation
import XtreamKit

/// Link tecno:// usati da widget, Comandi Rapidi e Siri (tecno://vpn resta a VPNMonitor):
///
///   tecno://live/<streamId>   avvia quel canale (scheda Live TV)
///   tecno://live/last         avvia l'ultimo canale guardato
///   tecno://live              apre la scheda Live TV
///   tecno://tab/<home|live|film|serie|cerca|download|guida>
///                             apre la scheda (guida = Live TV + Guida TV)
///   tecno://cerca?q=<testo>   cerca il testo nella scheda Cerca
///   tecno://guida             come tecno://tab/guida
///
/// Le richieste restano "in attesa" in AppState (`pendingLiveStreamID`, `pendingTab`,
/// `pendingSearch`, `pendingOpenGuide`) finché le schede non compaiono: funzionano
/// anche ad app appena aperta, mentre si ricollega all'account.
@MainActor
enum DeepLinkRouter {

    /// Schede raggiungibili con tecno://tab/<nome>.
    static let tabNames: Set<String> = ["home", "live", "film", "serie", "cerca", "download", "guida"]

    /// Gestisce un link tecno://; restituisce false se non lo riconosce.
    @discardableResult
    static func handle(_ url: URL, app: AppState) -> Bool {
        guard url.scheme?.lowercased() == "tecno" else { return false }
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }

        switch host {
        case "live":
            guard let first = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !first.isEmpty else {
                openTab("live", app: app)
                return true
            }
            if first.lowercased() == "last" || first.lowercased() == "ultimo" {
                Task { await playLastChannel(app: app) }
            } else {
                play(streamId: first, app: app)
            }
            return true

        case "tab":
            let name = (parts.first ?? "live").lowercased()
            guard tabNames.contains(name) else { return false }
            openTab(name, app: app)
            return true

        case "cerca":
            let q = queryValue("q", in: url) ?? parts.joined(separator: " ")
            search(q, app: app)
            return true

        case "guida":
            openTab("guida", app: app)
            return true

        default:
            return false
        }
    }

    // MARK: - azioni (usate anche dagli App Intents)

    /// Avvia il canale con questo id nella scheda Live TV.
    static func play(streamId: String, app: AppState) {
        guard !streamId.isEmpty else { return }
        // Canale già a schermo intero: niente chiusura e riapertura (con una sola
        // connessione il server rifiuterebbe la riapertura per 10–40 s).
        guard streamId != app.playingLiveStreamID else { return }
        app.pendingLiveStreamID = streamId
    }

    /// Apre una scheda ("guida" = Live TV con la Guida TV aperta).
    static func openTab(_ name: String, app: AppState) {
        app.pendingTab = name
    }

    /// Cerca il testo nella scheda Cerca (testo vuoto: apre solo la scheda).
    static func search(_ text: String, app: AppState) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            openTab("cerca", app: app)
        } else {
            app.pendingSearch = t
        }
    }

    /// Avvia l'ultimo canale guardato. Restituisce il canale (se si trova nella lista),
    /// `nil` se non c'è ancora un canale da riprendere (in quel caso apre Live TV).
    @discardableResult
    static func playLastChannel(app: AppState) async -> XtreamLiveStream? {
        guard let id = await lastChannelID(app: app) else {
            openTab("live", app: app)
            return nil
        }
        let channel = (try? await app.live())?.items.first(where: { $0.streamId == id })
        play(streamId: id, app: app)
        return channel
    }

    /// Id dell'ultimo canale: quello salvato dal player ("lastLiveChannel") se esiste
    /// nella lista dell'account attivo, altrimenti il primo dei "Visti di recente".
    static func lastChannelID(app: AppState) async -> String? {
        var candidates: [String] = []
        if let last = UserDefaults.standard.string(forKey: "lastLiveChannel"), !last.isEmpty {
            candidates.append(last)
        }
        for id in app.recentChannelIDs where !candidates.contains(id) { candidates.append(id) }
        guard !candidates.isEmpty else { return nil }
        // "lastLiveChannel" vale per tutti gli account: si preferisce un canale
        // che esiste davvero nella lista attiva (copia in memoria o salvata).
        if let r = try? await app.live(), !r.items.isEmpty {
            // Mai un canale bloccato dal controllo genitori (lo sblocco non sopravvive al riavvio):
            // si passa al primo dei recenti ancora permesso.
            let blocked = app.hiddenCategoryIDs(r.cats)
            let ids = Set(r.items.filter { !blocked.contains($0.categoryId ?? "") }.map { $0.streamId })
            return candidates.first(where: { ids.contains($0) })
        }
        return candidates.first
    }

    private static func queryValue(_ name: String, in url: URL) -> String? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let v = items.first(where: { $0.name.lowercased() == name })?.value else { return nil }
        // Alcune app codificano gli spazi con "+".
        return v.replacingOccurrences(of: "+", with: " ")
    }
}

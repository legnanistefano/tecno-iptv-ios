import AppIntents
import Foundation
import XtreamKit

// Azioni per Siri e Comandi Rapidi (App Intents, iOS 16+). Girano nell'app stessa:
// ognuna la apre (openAppWhenRun) e lascia la richiesta in AppState, come fanno i
// link tecno:// del widget (vedi DeepLinkRouter).

/// Attende che l'app abbia creato il suo stato (avvio a freddo da Siri).
@MainActor
enum IntentSupport {
    static func appState() async -> AppState? {
        for _ in 0..<50 {
            if let a = AppState.current { return a }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return AppState.current
    }

    /// Nessun account configurato: le azioni non hanno niente da aprire.
    static func needsLogin(_ app: AppState) -> Bool {
        app.account == nil
    }

    static let loginDialog: IntentDialog = "Apri Tecno e accedi al tuo abbonamento, poi riprova."
}

// MARK: - Apri canale

struct ApriCanaleIntent: AppIntent {
    static var title: LocalizedStringResource = "Apri canale"
    static var description = IntentDescription("Apre Tecno e avvia in diretta il canale con questo nome.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Canale", requestValueDialog: "Quale canale vuoi guardare?")
    var canale: String

    static var parameterSummary: some ParameterSummary {
        Summary("Guarda \(\.$canale) su Tecno")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = await IntentSupport.appState() else {
            return .result(dialog: "Tecno non è ancora pronta, riprova tra un attimo.")
        }
        if IntentSupport.needsLogin(app) {
            return .result(dialog: IntentSupport.loginDialog)
        }
        let text = canale.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            DeepLinkRouter.openTab("live", app: app)
            return .result(dialog: "Ecco i canali.")
        }
        guard let catalog = try? await app.live() else {
            // Lista non disponibile (senza rete e mai scaricata): almeno la ricerca.
            DeepLinkRouter.search(text, app: app)
            return .result(dialog: "Non riesco a leggere la lista dei canali: cerco «\(text)» in Tecno.")
        }
        // Mai i canali bloccati dal controllo genitori.
        let blocked = app.hiddenCategoryIDs(catalog.cats)
        let channels = catalog.items.filter { !blocked.contains($0.categoryId ?? "") }
        // A parità di somiglianza: prima i preferiti, poi i più visti di recente.
        var preferred: [String: Int] = [:]
        for (i, id) in app.recentChannelIDs.enumerated() { preferred[id] = 100 - i }
        for ch in channels where app.isFavorite("live", ch.streamId) {
            preferred[ch.streamId] = (preferred[ch.streamId] ?? 0) + 1000
        }
        if let ch = ChannelMatcher.bestMatch(text, in: channels, preferred: preferred) {
            DeepLinkRouter.play(streamId: ch.streamId, app: app)
            return .result(dialog: "Avvio \(ch.name).")
        }
        DeepLinkRouter.search(text, app: app)
        return .result(dialog: "Non ho trovato il canale «\(text)»: lo cerco in Tecno.")
    }
}

// MARK: - Ultimo canale

struct UltimoCanaleIntent: AppIntent {
    static var title: LocalizedStringResource = "Ultimo canale"
    static var description = IntentDescription("Apre Tecno e riprende l'ultimo canale guardato.")
    static var openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = await IntentSupport.appState() else {
            return .result(dialog: "Tecno non è ancora pronta, riprova tra un attimo.")
        }
        if IntentSupport.needsLogin(app) {
            return .result(dialog: IntentSupport.loginDialog)
        }
        guard await DeepLinkRouter.lastChannelID(app: app) != nil else {
            DeepLinkRouter.openTab("live", app: app)
            return .result(dialog: "Non hai ancora guardato nessun canale: ecco la lista.")
        }
        if let ch = await DeepLinkRouter.playLastChannel(app: app) {
            return .result(dialog: "Riprendo \(ch.name).")
        }
        return .result(dialog: "Riprendo l'ultimo canale.")
    }
}

// MARK: - Apri la guida

struct ApriGuidaIntent: AppIntent {
    static var title: LocalizedStringResource = "Apri la guida"
    static var description = IntentDescription("Apre la Guida TV di Tecno.")
    static var openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = await IntentSupport.appState() else {
            return .result(dialog: "Tecno non è ancora pronta, riprova tra un attimo.")
        }
        if IntentSupport.needsLogin(app) {
            return .result(dialog: IntentSupport.loginDialog)
        }
        DeepLinkRouter.openTab("guida", app: app)
        return .result(dialog: "Ecco la Guida TV.")
    }
}

// MARK: - Cerca in Tecno

struct CercaInTecnoIntent: AppIntent {
    static var title: LocalizedStringResource = "Cerca in Tecno"
    static var description = IntentDescription("Cerca fra canali, film e serie di Tecno.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Testo", requestValueDialog: "Cosa vuoi cercare?")
    var testo: String

    static var parameterSummary: some ParameterSummary {
        Summary("Cerca \(\.$testo) in Tecno")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = await IntentSupport.appState() else {
            return .result(dialog: "Tecno non è ancora pronta, riprova tra un attimo.")
        }
        if IntentSupport.needsLogin(app) {
            return .result(dialog: IntentSupport.loginDialog)
        }
        let t = testo.trimmingCharacters(in: .whitespacesAndNewlines)
        DeepLinkRouter.search(t, app: app)
        if t.isEmpty { return .result(dialog: "Ecco la ricerca.") }
        return .result(dialog: "Cerco «\(t)».")
    }
}

// MARK: - frasi per Siri (Comandi Rapidi dell'app, senza configurazione)

/// Ogni frase deve contenere il nome dell'app (\(.applicationName)).
/// "Apri canale" chiede poi a voce quale canale (il testo libero non può stare nella frase).
struct TecnoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: UltimoCanaleIntent(),
            phrases: [
                "Ultimo canale su \(.applicationName)",
                "Riprendi \(.applicationName)",
                "Riprendi la diretta su \(.applicationName)",
                "Metti l'ultimo canale su \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: ApriCanaleIntent(),
            phrases: [
                "Apri un canale su \(.applicationName)",
                "Guarda un canale su \(.applicationName)",
                "Metti un canale su \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: ApriGuidaIntent(),
            phrases: [
                "Apri la guida di \(.applicationName)",
                "Guida TV di \(.applicationName)",
                "Cosa c'è in TV su \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: CercaInTecnoIntent(),
            phrases: [
                "Cerca in \(.applicationName)",
                "Cerca su \(.applicationName)"
            ]
        )
    }
}

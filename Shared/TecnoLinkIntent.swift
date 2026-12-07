import AppIntents
import Foundation

// >>> onda5-system
/// Azione "Apri in Tecno": apre l'app e segue un link tecno:// (vedi DeepLinkRouter).
///
/// La usano i pulsanti del Centro di Controllo (iOS 18, TecnoWidget/TecnoControls.swift).
/// Il file è in entrambi i target (app e widget): con `openAppWhenRun` il sistema apre
/// l'app ed esegue `perform()` lì, dove `TecnoLinkBridge.handler` passa il link al router.
struct ApriLinkTecnoIntent: AppIntent {
    static var title: LocalizedStringResource = "Apri in Tecno"
    static var description = IntentDescription("Apre Tecno sull'ultimo canale, su una scheda o sulla guida TV.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Link")
    var link: String

    init() {}

    init(link: String) {
        self.link = link
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let url = URL(string: link), url.scheme?.lowercased() == "tecno" {
            await TecnoLinkBridge.deliver(url)
        }
        return .result()
    }
}

/// Ponte tra l'azione (codice condiviso) e il router dell'app: l'app imposta
/// `handler` all'avvio. Nell'estensione resta nil (lì l'azione non fa nulla).
@MainActor
enum TecnoLinkBridge {
    static var handler: ((URL) -> Void)?

    /// Consegna il link; all'avvio a freddo attende (max 5 s) che l'app sia pronta.
    static func deliver(_ url: URL) async {
        for _ in 0..<50 {
            if let h = handler {
                h(url)
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
// <<< onda5-system

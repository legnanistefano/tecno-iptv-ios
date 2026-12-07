import AppIntents
import SwiftUI
import WidgetKit

// >>> onda5-system
// Pulsanti del Centro di Controllo (iOS 18): aprono Tecno con un link tecno://
// tramite l'azione condivisa ApriLinkTecnoIntent (Shared/TecnoLinkIntent.swift),
// che gira nell'app (openAppWhenRun) e passa il link a DeepLinkRouter.

/// "Ultimo canale": riprende la diretta dell'ultimo canale guardato.
@available(iOS 18.0, *)
struct UltimoCanaleControl: ControlWidget {
    static let kind = "it.iptvremote.app.widget.control.ultimo-canale"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ApriLinkTecnoIntent(link: "tecno://live/last")) {
                Label("Ultimo canale", systemImage: "play.tv.fill")
            }
        }
        .displayName("Ultimo canale")
        .description("Apre Tecno e riprende l'ultimo canale guardato.")
    }
}

/// "Guida TV": apre la scheda Live TV con la guida.
@available(iOS 18.0, *)
struct GuidaTVControl: ControlWidget {
    static let kind = "it.iptvremote.app.widget.control.guida"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ApriLinkTecnoIntent(link: "tecno://tab/guida")) {
                Label("Guida TV", systemImage: "list.bullet.rectangle")
            }
        }
        .displayName("Guida TV")
        .description("Apre la guida TV di Tecno.")
    }
}
// <<< onda5-system

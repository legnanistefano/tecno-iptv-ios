import Foundation
import Combine

/// Ponte fra i comandi del telecomando (Apple Watch) e il lettore attualmente aperto
/// sull'iPhone (`PlayerView` / `VLCController`).
///
/// Il lettore, quando compare, registra qui le sue azioni (`attach`) e pubblica lo stato
/// "ora in riproduzione" (`report`); alla chiusura le toglie (`detach`). Il `WatchBridge`
/// chiama i comandi (`playPause`, `next`, …) e osserva lo stato pubblicato per rispedirlo
/// al Watch. Così il Watch non riproduce nulla: dice solo all'iPhone cosa fare.
@MainActor
final class PlayerRemote: ObservableObject {

    static let shared = PlayerRemote()

    /// Azioni fornite dal lettore aperto. Quelle facoltative (nil) restano disabilitate.
    struct Handlers {
        var playPause: () -> Void
        var stop: () -> Void
        /// Diretta: canale successivo. Serie: episodio successivo.
        var next: (() -> Void)? = nil
        /// Diretta: canale precedente.
        var previous: (() -> Void)? = nil
        /// Volume di sistema su/giù di un passo (+1 / −1).
        var volume: ((Int) -> Void)? = nil
    }

    private var handlers: Handlers?

    /// Stato mostrato sul Watch ("Ora in onda").
    @Published private(set) var active = false
    @Published private(set) var title = ""
    @Published private(set) var playing = false
    @Published private(set) var live = false
    @Published private(set) var canNext = false
    @Published private(set) var canPrevious = false

    private init() {}

    // MARK: - lato lettore (PlayerView)

    /// Il lettore è comparso: registra le sue azioni.
    func attach(_ h: Handlers) {
        handlers = h
        // Si assegna solo se cambia: ogni assegnazione di @Published avvisa WatchBridge,
        // che rispedisce al Watch tutto il contesto (elenco dei canali compreso).
        if canNext != (h.next != nil) { canNext = h.next != nil }
        if canPrevious != (h.previous != nil) { canPrevious = h.previous != nil }
        if !active { active = true }
    }

    /// Il lettore si è chiuso: niente più comandi (se è ancora lui a essere attaccato).
    func detach() {
        handlers = nil
        if active { active = false }
        if !title.isEmpty { title = "" }
        if playing { playing = false }
        if live { live = false }
        if canNext { canNext = false }
        if canPrevious { canPrevious = false }
    }

    /// Aggiorna lo stato "ora in riproduzione" (chiamato dal lettore quando cambia).
    func report(title: String, playing: Bool, live: Bool) {
        // Chiamato ogni secondo dal lettore: si pubblica solo ciò che è cambiato.
        if self.title != title { self.title = title }
        if self.playing != playing { self.playing = playing }
        if self.live != live { self.live = live }
    }

    // MARK: - lato telecomando (WatchBridge)

    var isActive: Bool { handlers != nil }

    func playPause() { handlers?.playPause() }
    func next() { handlers?.next?() }
    func previous() { handlers?.previous?() }
    func stop() { handlers?.stop() }
    func volume(_ direction: Int) { handlers?.volume?(direction) }
}

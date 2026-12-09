import Foundation
import Combine
import WatchConnectivity
import XtreamKit

/// Lato iPhone del telecomando su Apple Watch (WatchConnectivity).
///
/// - MANDA al Watch, via `updateApplicationContext` (sempre l'ultimo stato), l'elenco dei
///   canali preferiti e di quelli visti di recente, più lo stato "ora in riproduzione"
///   (titolo, play/pausa).
/// - RICEVE dal Watch, via `sendMessage`, i comandi: avvia un canale per id, play/pausa,
///   canale successivo/precedente, volume su/giù, stop.
///
/// I comandi sono collegati al percorso già esistente dell'app: avviare un canale passa
/// da `DeepLinkRouter` (`app.pendingLiveStreamID`), così il lettore si apre da solo nella
/// scheda Live TV; play/pausa, successivo/precedente, volume e stop passano da
/// `PlayerRemote`, che è collegato al lettore aperto. La riproduzione resta sull'iPhone.
///
/// Le chiavi del protocollo sono le stesse usate dall'app watchOS (vedi `WatchConnector`).
@MainActor
final class WatchBridge: NSObject, ObservableObject {

    static let shared = WatchBridge()

    private weak var app: AppState?
    private var cancellables: Set<AnyCancellable> = []
    private var pushTask: Task<Void, Never>?

    /// Chiavi del contesto mandato al Watch.
    private enum K {
        static let channels = "channels"   // [[id, name, fav]]
        static let np = "np"               // stato "ora in riproduzione"
        static let rev = "rev"             // numero crescente: forza l'aggiornamento
    }
    private var rev = 0
    private var started = false

    private override init() { super.init() }

    /// Avvia la sessione e si mette in ascolto dei cambi (preferiti, recenti, stato lettore).
    func start(app: AppState) {
        self.app = app
        guard !started, WCSession.isSupported() else { return }
        started = true
        let session = WCSession.default
        session.delegate = self
        session.activate()

        // Qualsiasi cambio nell'elenco (preferiti/recenti) o nello stato del lettore
        // rimanda al Watch il contesto aggiornato (con una piccola attesa anti-raffica).
        app.$favorites.dropFirst().map { _ in () }
            .merge(with: app.$recentChannelIDs.dropFirst().map { _ in () })
            .merge(with: PlayerRemote.shared.objectWillChange.map { _ in () })
            .sink { [weak self] _ in self?.scheduleContextPush() }
            .store(in: &cancellables)
    }

    // MARK: - invio al Watch

    private func scheduleContextPush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.pushContext()
        }
    }

    /// Costruisce e manda l'ultimo stato (canali + "ora in riproduzione").
    private func pushContext() async {
        guard let app, WCSession.isSupported(),
              WCSession.default.activationState == .activated,
              // Senza Watch abbinato con l'app installata il contesto non serve a nessuno.
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }

        let channels = await buildChannels(app: app)
        let remote = PlayerRemote.shared
        var context: [String: Any] = [K.channels: channels]
        if remote.active {
            context[K.np] = [
                "active": true,
                "title": remote.title,
                "playing": remote.playing,
                "live": remote.live,
                "canNext": remote.canNext,
                "canPrev": remote.canPrevious,
            ]
        } else {
            context[K.np] = ["active": false]
        }
        rev += 1
        context[K.rev] = rev
        try? WCSession.default.updateApplicationContext(context)
    }

    /// Preferiti (canali) in cima, poi i visti di recente, con nome e logo risolti dalla
    /// lista dei canali (copia in memoria o salvata: niente attese di rete).
    private func buildChannels(app: AppState) async -> [[String: Any]] {
        let favIDs = app.favorites
            .filter { $0.hasPrefix("live:") }
            .map { String($0.dropFirst("live:".count)) }
        let favSet = Set(favIDs)
        // Recenti non già tra i preferiti.
        let recentIDs = app.recentChannelIDs.filter { !favSet.contains($0) }

        guard !favSet.isEmpty || !recentIDs.isEmpty,
              let r = try? await app.live() else { return [] }
        let byID = Dictionary(r.items.map { ($0.streamId, $0) }, uniquingKeysWith: { a, _ in a })
        // Mai i canali bloccati dal controllo genitori.
        let blocked = app.hiddenCategoryIDs(r.cats)

        func entry(_ id: String, fav: Bool) -> [String: Any]? {
            guard let ch = byID[id], !blocked.contains(ch.categoryId ?? "") else { return nil }
            var e: [String: Any] = ["id": ch.streamId, "name": ch.name, "fav": fav]
            if let icon = ch.icon, !icon.isEmpty { e["icon"] = icon }
            return e
        }

        var out: [[String: Any]] = []
        for id in favIDs { if let e = entry(id, fav: true) { out.append(e) } }
        for id in recentIDs { if let e = entry(id, fav: false) { out.append(e) } }
        // Max 40: il Watch ne mostra pochi e il contesto deve restare leggero.
        return Array(out.prefix(40))
    }

    // MARK: - comandi ricevuti dal Watch

    private func handle(_ message: [String: Any]) {
        guard let app else { return }
        let cmd = (message["cmd"] as? String) ?? ""
        switch cmd {
        case "play":
            if let id = message["id"] as? String { DeepLinkRouter.play(streamId: id, app: app) }
        case "last":
            Task { await DeepLinkRouter.playLastChannel(app: app) }
        case "playpause":
            PlayerRemote.shared.playPause()
        case "next":
            PlayerRemote.shared.next()
        case "prev":
            PlayerRemote.shared.previous()
        case "stop":
            PlayerRemote.shared.stop()
        case "vol":
            PlayerRemote.shared.volume((message["d"] as? Int) ?? 0)
        case "sync":
            scheduleContextPush()
        default:
            break
        }
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.scheduleContextPush() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Passaggio a un altro Watch: riattiva per il nuovo.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.scheduleContextPush() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.scheduleContextPush() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.handle(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in self.handle(message) }
        replyHandler(["ok": true])
    }
}

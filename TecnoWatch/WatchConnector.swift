import Foundation
import Combine
import WatchConnectivity

/// Lato Apple Watch del telecomando. Riceve dall'iPhone (via `applicationContext`) l'elenco
/// dei canali e lo stato "ora in riproduzione"; manda all'iPhone (via `sendMessage`) i comandi.
///
/// Le chiavi del protocollo sono le stesse usate dall'app iOS (vedi `WatchBridge`).
@MainActor
final class WatchConnector: NSObject, ObservableObject {

    static let shared = WatchConnector()

    @Published private(set) var channels: [WatchChannel] = []
    @Published private(set) var nowPlaying: WatchNowPlaying = .idle
    /// iPhone raggiungibile adesso (app in primo piano): serve ai comandi immediati.
    @Published private(set) var reachable = false
    /// Un comando non è partito perché l'iPhone non era raggiungibile.
    @Published var unreachableNotice = false

    private override init() { super.init() }

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    // MARK: - comandi verso l'iPhone

    /// Avvia quel canale sull'iPhone (apre il lettore nella scheda Live TV).
    func play(_ channel: WatchChannel) { send(["cmd": "play", "id": channel.id]) }

    func playPause() { send(["cmd": "playpause"]) }
    func next() { send(["cmd": "next"]) }
    func previous() { send(["cmd": "prev"]) }
    func stop() { send(["cmd": "stop"]) }
    func volumeUp() { send(["cmd": "vol", "d": 1]) }
    func volumeDown() { send(["cmd": "vol", "d": -1]) }
    /// Chiede all'iPhone di rimandare subito l'ultimo stato.
    func requestSync() { send(["cmd": "sync"]) }

    private func send(_ message: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard session.isReachable else {
            // iPhone non raggiungibile: niente comando, avviso all'utente.
            unreachableNotice = true
            return
        }
        session.sendMessage(message, replyHandler: nil, errorHandler: { [weak self] _ in
            Task { @MainActor in self?.unreachableNotice = true }
        })
    }

    // MARK: - stato ricevuto

    private func apply(_ context: [String: Any]) {
        if let raw = context["channels"] as? [[String: Any]] {
            channels = raw.compactMap(WatchChannel.init)
        }
        if let np = context["np"] as? [String: Any] {
            nowPlaying = WatchNowPlaying(np)
        }
    }
}

extension WatchConnector: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            self.reachable = session.isReachable
            // Primo stato: usa il contesto già ricevuto e chiedine uno fresco.
            self.apply(session.receivedApplicationContext)
            if activationState == .activated { self.requestSync() }
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.apply(applicationContext) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.reachable = session.isReachable
            if session.isReachable { self.requestSync() }
        }
    }
}

import SwiftUI
import UIKit
import AVFoundation
import XtreamKit

/// Cosa sta suonando nel mini-lettore: serve a riaprire lo schermo intero com'era
/// (stesso lettore VLC, stessa lista canali per lo zapping, stessi episodi).
struct MiniPlayerSession: Identifiable {
    let id = UUID()
    let controller: VLCController
    /// Indirizzo in riproduzione adesso (dopo zapping o episodio successivo).
    var url: URL
    var title: String
    let live: Bool
    var resumeKey: String?
    var channels: [XtreamLiveStream] = []
    var channelIndex: Int = 0
    var episodes: [EpisodeQueueItem] = []
    var episodeIndex: Int = 0
    /// Timer di spegnimento ereditato dallo schermo intero (nil = spento).
    var sleepDeadline: Date?
    // >>> onda5-fix
    /// Timer "fine programma"/"fine film": la scadenza segue la riproduzione
    /// (in pausa si sposta in avanti invece di scattare).
    var sleepFollowsPlayback = false
    /// Comandi della piattaforma da cui è partito (nil = quelli di Tecno).
    var skin: PlayerSkin?
    // <<< onda5-fix
}

/// Mini-lettore in-app: il lettore VLC dello schermo intero, ridotto con "Riduci",
/// continua a suonare in un riquadro sopra le schede (stessa superficie video, che si
/// sposta). Tocco sul riquadro: lo schermo intero riprende LO STESSO lettore, senza
/// riaprire il flusso (il server Xtream rifiuta per un po' la riapertura dello stesso canale).
///
/// Regole:
/// - un nuovo contenuto aperto da qualunque schermata ferma il mini (`prepareForNewPlayback`),
///   salvo lo stesso canale ancora sano, che viene adottato dal nuovo player (`claim`);
/// - multischermo, logout e cambio account fermano il mini;
/// - mentre il mini è attivo tiene lui schermata di blocco (NowPlayingService) e
///   telecomando del Watch (PlayerRemote), e li lascia puliti quando si ferma o passa
///   allo schermo intero.
@MainActor
final class MiniPlayerCenter: ObservableObject {

    static let shared = MiniPlayerCenter()

    /// Contenuto nel mini-lettore (nil = mini chiuso).
    @Published private(set) var session: MiniPlayerSession?
    /// Ritorno allo schermo intero richiesto dal tocco sul mini (lo presenta MainTabView).
    @Published var restoring: MiniPlayerSession?

    private weak var app: AppState?
    /// Lettore passato (o in passaggio) a un PlayerView: non va fermato.
    private var claimed: VLCController?
    /// Timer di spegnimento da restituire allo schermo intero.
    private var handedSleepDeadline: Date?
    private var tickTask: Task<Void, Never>?
    private var sleepFading = false
    private var observers: [NSObjectProtocol] = []
    /// Zapping dal mini (schermata di blocco, Watch) in attesa: si apre solo l'ultimo canale.
    private var zapTask: Task<Void, Never>?
    private var pendingZap: (controller: VLCController, url: URL)?

    private init() {
        let nc = NotificationCenter.default
        // Schermo bloccato / app in background: come PlayerView, solo audio (decodifica video spenta).
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                        object: nil, queue: .main) { _ in
            Task { @MainActor in MiniPlayerCenter.shared.session?.controller.enterBackground() }
        })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                        object: nil, queue: .main) { _ in
            Task { @MainActor in MiniPlayerCenter.shared.session?.controller.enterForeground() }
        })
    }

    var isActive: Bool { session != nil }

    // MARK: - dallo schermo intero al mini ("Riduci")

    /// PlayerView si chiude con "Riduci": il mini prende il lettore. false = non preso
    /// (lettore già fermo): chi chiama lo ferma come al solito.
    func adopt(_ s: MiniPlayerSession, app: AppState) -> Bool {
        guard s.controller.isRunning else { return false }
        if let old = session, old.controller !== s.controller {
            release(old)
            old.controller.stop()
        }
        self.app = app
        claimed = nil
        handedSleepDeadline = nil
        sleepFading = false
        var s = s
        if let d = s.sleepDeadline, d <= Date() { s.sleepDeadline = nil }
        session = s
        if !s.url.isFileURL { DownloadManager.shared.beginPlayback("mini-player") }
        let ctl = s.controller
        ctl.applyMultiViewFit()          // nel riquadro piccolo sempre "Adatta" (formato salvato intatto)
        hook(ctl, live: s.live)
        registerRemote()
        startTicker()
        return true
    }

    // MARK: - dal mini allo schermo intero

    /// Tocco sul mini: riapre lo schermo intero con lo stesso lettore.
    func expand() {
        guard let s = session, restoring == nil else { return }
        flushPendingZap()
        release(s, handOff: true)
        claimed = s.controller
        handedSleepDeadline = s.sleepDeadline
        session = nil
        restoring = s
    }

    /// Un PlayerView sta per aprire `url`: se il mini suona proprio quel canale (diretta
    /// sana), il suo lettore passa al player invece di riaprire il flusso.
    /// Non pubblica nulla: si può chiamare durante la costruzione della vista.
    func claim(url: URL, live: Bool) -> VLCController? {
        // onda5-fix: anche in pausa o in differita (continuingFromMini le gestisce).
        guard live, let s = session, s.live, s.controller.isRunning, !s.controller.failed,
              s.controller.sourceURL == url else { return nil }
        claimed = s.controller
        return s.controller
    }

    /// Chiamata all'avvio del PlayerView: true = il suo lettore viene dal mini (continua
    /// senza riaprire). Il mini si chiude e lascia schermata di blocco e Watch al player.
    func consumeClaim(_ ctl: VLCController) -> Bool {
        guard let c = claimed, c === ctl else { return false }
        claimed = nil
        if let s = session, s.controller === ctl {
            flushPendingZap()
            handedSleepDeadline = s.sleepDeadline
            release(s, handOff: true)
            session = nil
        }
        return true
    }

    /// Timer di spegnimento del mini da riportare nello schermo intero (una volta sola).
    func takeSleepDeadline() -> Date? {
        defer { handedSleepDeadline = nil }
        guard let d = handedSleepDeadline, d > Date() else { return nil }
        return d
    }

    /// Un altro contenuto sta per partire (PlayerView non adottato dal mini): ferma il mini.
    func prepareForNewPlayback() {
        stop()
    }

    // MARK: - stop

    /// Ferma il mini (X, swipe giù, Watch, nuovo contenuto, multischermo, logout).
    func stop() {
        cancelPendingZap()
        claimed = nil
        handedSleepDeadline = nil
        guard let s = session else { return }
        release(s)
        saveResume(s)
        s.controller.stop()
        s.controller.restoreVolume()
        session = nil
    }

    /// Stacca dal lettore tutto ciò che il mini gli aveva agganciato.
    /// `handOff`: il lettore passa allo schermo intero e continua (la Live Activity resta).
    private func release(_ s: MiniPlayerSession, handOff: Bool = false) {
        tickTask?.cancel(); tickTask = nil
        sleepFading = false
        let ctl = s.controller
        ctl.onTick = nil
        ctl.onEnded = nil
        ctl.onRecordingStopped = nil
        ctl.onTimeshiftLost = nil
        if handOff { LiveActivityManager.shared.keepThroughHandOff() }   // onda5-system (merge)
        NowPlayingService.shared.deactivate()
        PlayerRemote.shared.detach()
        DownloadManager.shared.endPlayback("mini-player")
    }

    private func saveResume(_ s: MiniPlayerSession) {
        guard !s.live, let k = s.resumeKey, let app else { return }
        let secs = s.controller.currentSeconds
        if secs > 5 { app.setResume(k, seconds: secs, duration: s.controller.durationSeconds) }
        app.commitResume()
    }

    // MARK: - lettore

    private func hook(_ ctl: VLCController, live: Bool) {
        ctl.onTick = { [weak ctl] secs, dur in
            guard !live, let k = ctl?.resumeKey else { return }
            Task { @MainActor in MiniPlayerCenter.shared.app?.setResume(k, seconds: secs, duration: dur) }
        }
        ctl.onEnded = {
            Task { @MainActor in MiniPlayerCenter.shared.contentEnded() }
        }
        ctl.onRecordingStopped = nil
        // nil: una differita persa torna da sola alla diretta (vedi VLCController).
        ctl.onTimeshiftLost = nil
    }

    /// Fine vera del film/episodio nel mini: episodio successivo se c'è, altrimenti chiude.
    private func contentEnded() {
        guard var s = session, !s.live else { return }
        let ctl = s.controller
        if let k = s.resumeKey, ctl.durationSeconds > 0 {
            app?.markWatched(k, duration: ctl.durationSeconds)
            app?.commitResume()
        }
        let next = s.episodeIndex + 1
        guard next < s.episodes.count,
              !VPNMonitor.shared.needsGate(for: s.episodes[next].url) else {
            stopKeepingResume()
            return
        }
        let ep = s.episodes[next]
        ep.onStart()
        s.episodeIndex = next
        s.title = ep.title
        s.resumeKey = ep.resumeKey
        s.url = ep.url
        ctl.resumeKey = ep.resumeKey
        session = s
        VLCController.activateAudioSession()
        ctl.switchTo(url: ep.url, live: false, startSeconds: app?.resumePosition(ep.resumeKey) ?? 0)
        registerRemote()
    }

    /// Chiusura a fine contenuto: la ripresa è già stata azzerata, non sovrascriverla.
    private func stopKeepingResume() {
        cancelPendingZap()
        claimed = nil
        guard let s = session else { return }
        release(s)
        s.controller.stop()
        s.controller.restoreVolume()
        session = nil
    }

    /// Diretta nel mini: canale successivo/precedente (schermata di blocco, Watch).
    private func zap(_ delta: Int) {
        guard var s = session, s.live, s.channels.count > 1, let c = app?.client else { return }
        let n = s.channels.count
        let i = ((s.channelIndex + delta) % n + n) % n
        let ch = s.channels[i]
        guard let u = c.playbackURL(live: ch) else { return }
        s.channelIndex = i
        s.title = ch.name
        s.url = u
        session = s
        // Breve attesa: premendo più volte di fila (alla cieca, dalla schermata di blocco)
        // si apre solo l'ultimo canale. Con una sola connessione ogni flusso intermedio
        // terrebbe occupato il server per 10–40 s.
        pendingZap = (s.controller, u)
        zapTask?.cancel()
        let wait: UInt64 = app?.userInfo?.maxConnections == 1 ? 1_200_000_000 : 800_000_000
        zapTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard !Task.isCancelled, let self else { return }
            self.flushPendingZap()
        }
        UserDefaults.standard.set(ch.streamId, forKey: "lastLiveChannel")
        app?.noteRecentChannel(ch.streamId)
        updateNowPlaying()
    }

    /// Apre subito il canale dello zapping in attesa (anche prima di passare allo schermo intero).
    private func flushPendingZap() {
        zapTask?.cancel(); zapTask = nil
        guard let p = pendingZap else { return }
        pendingZap = nil
        guard let s = session, s.controller === p.controller, s.url == p.url else { return }
        p.controller.switchTo(url: p.url, live: true)
    }

    private func cancelPendingZap() {
        zapTask?.cancel(); zapTask = nil
        pendingZap = nil
    }

    // MARK: - schermata di blocco e Watch

    private func registerRemote() {
        guard let s = session else { return }
        let ctl = s.controller
        let canZap = s.live && s.channels.count > 1
        var c = NowPlayingService.Commands(
            play: { ctl.play() },
            pause: { ctl.pause() },
            toggle: { ctl.toggle() }
        )
        if !s.live {
            c.skip = { secs in ctl.skip(Int32(secs.rounded())) }
            c.seek = { secs in ctl.seek(seconds: secs) }
        } else if canZap {
            c.next = { Task { @MainActor in MiniPlayerCenter.shared.zap(1) } }
            c.previous = { Task { @MainActor in MiniPlayerCenter.shared.zap(-1) } }
        }
        NowPlayingService.shared.activate(c)

        var h = PlayerRemote.Handlers(
            playPause: { ctl.toggle() },
            stop: { Task { @MainActor in MiniPlayerCenter.shared.stop() } }
        )
        // Volume dal Watch non disponibile qui: serve il cursore di sistema dello schermo intero.
        if canZap {
            h.next = { Task { @MainActor in MiniPlayerCenter.shared.zap(1) } }
            h.previous = { Task { @MainActor in MiniPlayerCenter.shared.zap(-1) } }
        }
        PlayerRemote.shared.attach(h)
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        guard let s = session else { return }
        let ctl = s.controller
        PlayerRemote.shared.report(title: s.title, playing: ctl.playing, live: s.live)
        guard NowPlayingService.shared.isActive else { return }
        var logo: String?
        var subtitle: String?
        if s.live {
            if s.channelIndex < s.channels.count {
                let ch = s.channels[s.channelIndex]
                logo = ch.icon
                subtitle = app?.epg.current(for: ch.epgChannelId)?.title
            }
            if ctl.livePaused || ctl.behindLive > 0 {
                subtitle = "In differita" + (subtitle.map { " · \($0)" } ?? "")
            } else if subtitle == nil {
                subtitle = "Diretta"
            }
        }
        NowPlayingService.shared.update(
            title: s.title, subtitle: subtitle, live: s.live,
            elapsed: ctl.currentSeconds, duration: ctl.durationSeconds,
            playing: ctl.playing, rate: ctl.rate, artworkURL: logo)
        // >>> onda5-system (merge): la Live Activity resta mentre la diretta continua nel mini.
        var number: Int?
        var program: EPGProgram?
        let behind = s.live ? ctl.secondsBehindLive(at: Date()) : 0
        if s.live, s.channelIndex < s.channels.count {
            let ch = s.channels[s.channelIndex]
            number = ch.number
            program = app?.epg.current(for: ch.epgChannelId, at: Date().addingTimeInterval(-behind))
        }
        LiveActivityManager.shared.playerUpdate(
            live: s.live, channelName: s.title, channelNumber: number,
            program: program, paused: ctl.livePaused, recording: false,
            behindLive: (ctl.livePaused || ctl.behindLive > 0) ? behind : 0, logoURL: logo)
        // <<< onda5-system
    }

    /// Ogni secondo: "In riproduzione" e timer di spegnimento.
    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                guard let self else { break }
                self.updateNowPlaying()
                self.slideSleepWhilePaused()     // onda5-fix
                self.checkSleep()
            }
        }
    }

    // MARK: - timer di spegnimento (ereditato dallo schermo intero)

    // >>> onda5-fix
    /// "Fine programma"/"fine film" con il lettore fermo: la scadenza si sposta di un
    /// secondo a ogni tick (anche la differita della diretta in pausa cresce così).
    private func slideSleepWhilePaused() {
        guard var s = session, s.sleepFollowsPlayback, let d = s.sleepDeadline,
              !sleepFading, !s.controller.playing else { return }
        s.sleepDeadline = d.addingTimeInterval(1)
        session = s
    }
    // <<< onda5-fix

    private func checkSleep() {
        guard let s = session, let d = s.sleepDeadline, !sleepFading, d <= Date() else { return }
        sleepFading = true
        let id = s.id
        s.controller.fadeOut(seconds: 5) {
            Task { @MainActor in
                let center = MiniPlayerCenter.shared
                guard let cur = center.session, cur.id == id else { return }
                center.sleepFading = false
                center.stop()
                if UIApplication.shared.applicationState == .background {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
        }
    }
}

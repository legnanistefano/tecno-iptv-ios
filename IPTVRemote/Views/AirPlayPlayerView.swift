import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer

/// Modalità "Trasmetti su TV / Auto": usa il lettore di sistema (AVPlayer) perché
/// è l'unico che iOS sa inviare via AirPlay — a una Apple TV, a una smart TV
/// AirPlay o, con CarPlay collegato e l'auto FERMA, allo schermo dell'auto
/// (iOS 26.4+, solo sulle auto che supportano "AirPlay video in CarPlay").
/// VLC resta il lettore normale sull'iPhone: questa modalità vale solo per HLS/MP4.
struct AirPlayPlayerView: View {
    let url: URL
    let title: String
    var startSeconds: Double = 0
    let onClose: (Double) -> Void

    @StateObject private var model = AirPlayPlaybackModel()

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            SystemPlayerController(player: model.player)
                .ignoresSafeArea()

            HStack(spacing: 10) {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Chiudi")
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(model.onExternalScreen ? "In onda sullo schermo esterno"
                         : (model.awaitingRoute ? "Scegli la TV: il video parte lì" : "Tocca l'icona AirPlay e scegli TV o auto"))
                        .font(.caption2).foregroundStyle(.white.opacity(0.75))
                }
                .foregroundStyle(.white)
                Spacer()
                AirPlayRouteButton()
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(.horizontal, 12)
            // Sotto i pulsanti del lettore di sistema (PiP, volume) in alto a sinistra:
            // altrimenti si sovrappongono.
            .padding(.top, 64)

            if model.awaitingRoute {
                // Il flusso non è ancora aperto: parte direttamente sulla TV scelta
                // (l'iPhone non occupa l'unica connessione dell'abbonamento).
                VStack(spacing: 12) {
                    Image(systemName: "airplayvideo").font(.system(size: 44))
                    Text("Tocca AirPlay in alto a destra e scegli la TV: il video parte direttamente lì.")
                        .font(.subheadline).multilineTextAlignment(.center)
                    Button { model.startPendingHere() } label: {
                        Label("Guarda sull'iPhone", systemImage: "iphone")
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
                .foregroundStyle(.white)
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let w = model.waitingText {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(w).font(.footnote).multilineTextAlignment(.center)
                    if model.serverBusy {
                        Text("Il server sta liberando la connessione precedente: riprovo da solo fra qualche secondo.")
                            .font(.caption2).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7))
                    }
                    if let d = model.diagnostic {
                        Text(d)
                            .font(.caption2.monospaced())
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .foregroundStyle(.white)
                .padding(16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            } else if model.onExternalScreen {
                VStack(spacing: 10) {
                    Image(systemName: "airplayvideo").font(.system(size: 52))
                    Text("Video sullo schermo esterno").font(.headline)
                    Text("In auto il video si vede solo a veicolo fermo:\nin marcia iOS passa automaticamente al solo audio.")
                        .font(.caption).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .alert("Non trasmissibile", isPresented: Binding(
            get: { model.errorText != nil },
            set: { if !$0 { model.errorText = nil } }
        )) {
            Button("OK") { close() }
        } message: {
            Text(model.errorText ?? "")
        }
        .onAppear {
            // Schermo acceso solo se il video si vede sull'iPhone (vedi AirPlayPlaybackModel):
            // con il video su TV/auto l'iPhone può bloccarsi e la trasmissione continua.
            // Il flusso parte quando si sceglie la TV (o con "Guarda sull'iPhone").
            model.playWhenRouted(url, startSeconds: startSeconds)
        }
        .onDisappear {
            // stop() lascia lo schermo libero: lo riprende PlayerView quando VLC riparte.
            model.stop()
        }
    }

    /// Chi la mostra (PlayerView) la toglie dallo schermo in `onClose`.
    private func close() {
        let secs = model.currentSeconds
        model.stop()
        onClose(secs)
    }

    /// URL adatta ad AirPlay: HLS o MP4. Per i canali Xtream il .ts si riscrive in .m3u8.
    static func compatibleURL(_ url: URL) -> URL? {
        switch url.pathExtension.lowercased() {
        case "m3u8", "mp4", "m4v", "mov":
            return url
        case "ts":
            // Registrazioni (file .ts locali): non esiste una versione .m3u8 da trasmettere.
            return url.isFileURL ? nil : url.deletingPathExtension().appendingPathExtension("m3u8")
        default:
            return nil   // mkv / avi / flussi grezzi: AVPlayer non li apre
        }
    }
}

/// Pulsante di sistema per scegliere TV / auto (AirPlay).
struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = true
        v.tintColor = .white
        v.activeTintColor = .systemBlue
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// AVPlayerViewController: comandi di sistema, AirPlay e Picture in Picture inclusi.
struct SystemPlayerController: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.updatesNowPlayingInfoCenter = true
        vc.videoGravity = .resizeAspect
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }
}

@MainActor
final class AirPlayPlaybackModel: ObservableObject {
    /// Lettore di sistema attivo in questo momento (AirPlay o Picture in Picture):
    /// il timer di spegnimento del player lo abbassa e lo ferma.
    static weak var active: AirPlayPlaybackModel?

    let player = AVPlayer()
    @Published var onExternalScreen = false
    @Published var errorText: String?
    // Avanzamento (solo con `trackTime()`: lo usa la modalità Picture in Picture).
    @Published private(set) var isPlaying = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    /// Testo mostrato mentre si riprova (server che libera la connessione, flusso fermo).
    /// Durante l'attesa lo schermo resta acceso e l'app chiede tempo in background:
    /// a iPhone bloccato, senza audio in corso, iOS la sospenderebbe e i tentativi
    /// non partirebbero più (la TV resterebbe ferma).
    @Published var waitingText: String? {
        didSet {
            updateScreenWake()
            holdBackground(waitingText != nil)
        }
    }
    /// L'ultimo errore indica la connessione occupata (403…): si spiega il perché.
    @Published private(set) var serverBusy = false
    /// Diagnostica visibile: ultimo errore (codice HTTP), tentativo, secondi di attesa.
    @Published private(set) var diagnostic: String?
    /// AirPlay: il flusso non si apre finché non si sceglie la TV (vedi `playWhenRouted`).
    @Published private(set) var awaitingRoute = false
    /// Chiamata a ogni aggiornamento di avanzamento o di play/pausa (schermata di blocco).
    var onUpdate: (() -> Void)?
    private var observations: [NSKeyValueObservation] = []
    /// Osservatori dell'item corrente: sostituiti a ogni caricamento.
    private var itemStatusObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var timeObserver: Any?
    /// Chiave di questo lettore in ScreenWake (blocco automatico dello schermo).
    private let wakeHolder = "system-player-" + UUID().uuidString

    init() {
        // Con TV/auto collegate il video va lì e continua anche a iPhone bloccato
        // (modalità di background "audio" in Info.plist, sessione .playback).
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        observations.append(player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] p, _ in
            let active = p.isExternalPlaybackActive
            Task { @MainActor in
                guard let self else { return }
                // Cambio di destinazione (iPhone ↔ TV) durante i tentativi: la finestra riparte.
                if active != self.onExternalScreen, self.failureSeriesStart != nil {
                    self.failureSeriesStart = Date()
                }
                self.onExternalScreen = active
                self.updateScreenWake()
            }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let playing = p.timeControlStatus == .playing
            Task { @MainActor in
                guard let self else { return }
                if playing { self.playbackStarted() }
                self.updateScreenWake()
            }
        })
    }

    /// Schermo dell'iPhone acceso se il video si vede QUI e sta andando (o si sta
    /// caricando), oppure mentre si aspetta/riprova (anche con la TV: vedi `waitingText`).
    /// Con il video su TV/auto che va regolarmente, in pausa o a lettore fermo, iOS può
    /// bloccare lo schermo come al solito.
    private func updateScreenWake() {
        let status = player.timeControlStatus
        let playingHere = player.currentItem != nil
            && !player.isExternalPlaybackActive
            && status != .paused
        let waitingOnTV = player.isExternalPlaybackActive && status == .waitingToPlayAtSpecifiedRate
        ScreenWake.keepAwake(playingHere || waitingOnTV || waitingText != nil, by: wakeHolder)
    }

    deinit {
        // Rete di sicurezza: un lettore sparito senza stop() non tiene acceso lo schermo.
        let holder = wakeHolder
        Task { @MainActor in
            ScreenWake.keepAwake(false, by: holder)
            DownloadManager.shared.endPlayback(holder)
        }
    }

    var currentSeconds: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? s : 0
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? session.setActive(true)
    }

    func play(_ url: URL, startSeconds: Double) {
        configureSession()
        removeRouteObserver()
        pending = nil
        awaitingRoute = false
        retryTask?.cancel(); retryTask = nil
        healthyTask?.cancel(); healthyTask = nil
        failureSeriesStart = nil
        attempt = 0
        serverBusy = false
        diagnostic = nil
        currentURL = url
        currentStart = startSeconds
        AirPlayPlaybackModel.active = self
        // Flusso aperto (anche sulla TV): con una sola connessione i download aspettano.
        if !url.isFileURL { DownloadManager.shared.beginPlayback(wakeHolder) }
        observeInterruptions()
        startWatchdog()
        load(url, startSeconds: startSeconds)
    }

    // MARK: AirPlay: il flusso parte direttamente sulla TV

    private var pending: (url: URL, start: Double)?
    private var routeObserver: NSObjectProtocol?

    /// È già scelta una destinazione esterna (TV AirPlay, auto).
    static var externalRouteActive: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            $0.portType == .airPlay || $0.portType == .carAudio
        }
    }

    /// AirPlay: se la TV è già scelta il flusso parte subito; altrimenti si aspetta che
    /// l'utente la scelga. Così l'iPhone non apre il flusso per conto suo: con una sola
    /// connessione la TV riceverebbe 403 finché il server non libera quella dell'iPhone
    /// (fino a ~40 s), e intanto il server libera anche quella di VLC appena chiuso.
    func playWhenRouted(_ url: URL, startSeconds: Double) {
        configureSession()          // così il pulsante AirPlay propone le TV (video)
        AirPlayPlaybackModel.active = self
        if Self.externalRouteActive {
            play(url, startSeconds: startSeconds)
            return
        }
        pending = (url, startSeconds)
        awaitingRoute = true
        if routeObserver == nil {
            routeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.routeChanged() }
            }
        }
    }

    private func routeChanged() {
        guard awaitingRoute, let p = pending, Self.externalRouteActive else { return }
        startPending(p)
    }

    /// Pulsante "Guarda sull'iPhone".
    func startPendingHere() {
        if let p = pending { startPending(p) }
    }

    private func startPending(_ p: (url: URL, start: Double)) {
        awaitingRoute = false
        pending = nil
        play(p.url, startSeconds: p.start)
    }

    private func removeRouteObserver() {
        if let o = routeObserver {
            NotificationCenter.default.removeObserver(o)
            routeObserver = nil
        }
    }

    // MARK: tentativi (connessione unica occupata, flusso fermo)

    /// Molti abbonamenti ammettono UNA sola connessione, e il server la considera
    /// occupata ancora per 10–40 s dopo che VLC (o la TV) ha chiuso il flusso: nel
    /// frattempo risponde 403 ("Non hai privilegi di accesso"). Invece di mostrare subito
    /// l'errore si riprova da soli finché il server non libera la connessione.
    /// La finestra si conta dall'inizio della serie di errori in corso (non dall'apertura):
    /// un intoppo dopo un'ora di visione ha di nuovo 120 s per risolversi.
    private let retryWindow: TimeInterval = 120
    private var failureSeriesStart: Date?
    private var attempt = 0
    private var retryTask: Task<Void, Never>?
    private var currentURL: URL?
    /// Punto da cui ripartire (film: aggiornato al punto raggiunto; diretta: 0).
    private var currentStart: Double = 0

    private func load(_ url: URL, startSeconds: Double) {
        attempt += 1
        waitingSince = nil
        clearItemObservers()
        let item = AVPlayerItem(url: url)
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let status = it.status
            Task { @MainActor in
                guard let self, self.player.currentItem === it else { return }
                switch status {
                case .readyToPlay:
                    if self.retryTask == nil, self.waitingText != nil { self.waitingText = nil }
                case .failed:
                    self.handleFailure(message: it.error?.localizedDescription ?? "", item: it)
                default:
                    break
                }
            }
        }
        let nc = NotificationCenter.default
        // Flusso interrotto a metà (403 sui segmenti, rete della TV): spesso l'item non
        // passa a .failed, arriva solo questa notifica.
        itemObservers.append(nc.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                            object: item, queue: .main) { [weak self] n in
            let err = n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let msg = err?.localizedDescription ?? "Riproduzione interrotta"
            guard let it = n.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem === it else { return }
                self.handleFailure(message: msg, item: it)
            }
        })
        // Diretta HLS chiusa dal server (la playlist "finisce"): per una diretta non è la
        // fine vera, si riaggancia. Per un film è la fine del contenuto: nessun tentativo.
        itemObservers.append(nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                            object: item, queue: .main) { [weak self] n in
            guard let it = n.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem === it else { return }
                let d = it.duration.seconds
                if d.isFinite && d > 0 { return }
                self.handleFailure(message: "La diretta si è interrotta", item: it)
            }
        })
        // Diagnostica: codice HTTP di ogni errore di rete (403 = connessione occupata).
        itemObservers.append(nc.addObserver(forName: .AVPlayerItemNewErrorLogEntry,
                                            object: item, queue: .main) { [weak self] n in
            guard let it = n.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem === it else { return }
                self.noteErrorLog(of: it)
            }
        })
        player.replaceCurrentItem(with: item)
        if startSeconds > 5 {
            player.seek(to: CMTime(seconds: startSeconds, preferredTimescale: 600))
        }
        player.volume = 1
        player.play()
    }

    private func clearItemObservers() {
        itemStatusObservation = nil
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemObservers.removeAll()
    }

    /// Il flusso suona: si toglie l'avviso di attesa. La serie di errori (finestra di
    /// 120 s e contatore) si azzera solo dopo 20 s di riproduzione stabile: una playlist
    /// che risponde ma con i segmenti in 403 suona un attimo e poi cade di nuovo, e non
    /// deve riaprire la finestra all'infinito.
    private func playbackStarted() {
        retryTask?.cancel(); retryTask = nil
        waitingSince = nil
        if waitingText != nil { waitingText = nil }
        if serverBusy { serverBusy = false }
        if diagnostic != nil { diagnostic = nil }
        healthyTask?.cancel()
        healthyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled,
                  self.player.timeControlStatus == .playing else { return }
            self.healthyTask = nil
            self.failureSeriesStart = nil
            self.attempt = 0
        }
    }

    private var healthyTask: Task<Void, Never>?

    /// Codice HTTP dell'ultimo errore dell'item (dal registro degli errori o, per il 403,
    /// dall'errore di CoreMedia -12660).
    private static func httpStatus(of it: AVPlayerItem) -> Int? {
        if let e = it.errorLog()?.events.last, e.errorStatusCode >= 400, e.errorStatusCode < 600 {
            return e.errorStatusCode
        }
        if let ns = it.error as NSError? {
            let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
            for err in [underlying, ns].compactMap({ $0 }) where err.domain == "CoreMediaErrorDomain" && err.code == -12660 {
                return 403
            }
        }
        return nil
    }

    private func noteErrorLog(of it: AVPlayerItem) {
        guard let e = it.errorLog()?.events.last else { return }
        let code = e.errorStatusCode
        let what = (code >= 400 && code < 600) ? "HTTP \(code)" : "\(e.errorDomain) \(code)"
        let comment = e.errorComment ?? ""
        diagnosticLine(what + (comment.isEmpty ? "" : " · \(comment)"))
    }

    private func diagnosticLine(_ what: String) {
        var s = "Ultimo errore: \(what) · tentativo \(attempt)"
        if let start = failureSeriesStart {
            s += " · \(Int(Date().timeIntervalSince(start))) s"
        }
        diagnostic = s
    }

    private func handleFailure(message: String, item: AVPlayerItem?) {
        guard let url = currentURL, errorText == nil else { return }
        // Un tentativo è già in programma: altri avvisi dello stesso item non contano.
        guard retryTask == nil else { return }
        healthyTask?.cancel(); healthyTask = nil
        let status = item.flatMap { Self.httpStatus(of: $0) }
        let formatError: Bool = {
            guard let code = (item?.error as? AVError)?.code else { return false }
            return code == .fileFormatNotRecognized || code == .decoderNotFound
        }()
        let notFound = status == 400 || status == 404 || status == 410
        let start = failureSeriesStart ?? Date()
        failureSeriesStart = start
        if let s = status {
            diagnosticLine("HTTP \(s)" + (message.isEmpty ? "" : " · \(message)"))
        } else if !message.isEmpty {
            diagnosticLine(message)
        }
        // File locali, flusso inesistente o formato non supportato: inutile riprovare.
        let canRetry = !url.isFileURL && !notFound && !formatError
            && Date().timeIntervalSince(start) < retryWindow
        guard canRetry else {
            waitingText = nil
            serverBusy = false
            var t: String
            if notFound {
                t = "Il server non trova questo flusso (HTTP \(status ?? 404))."
            } else if formatError {
                t = "Questo flusso non è compatibile con il lettore di sistema (AirPlay e Picture in Picture: serve HLS o MP4). Usa il lettore normale sull'iPhone."
            } else {
                t = "Il server non ha liberato la connessione in tempo (l'abbonamento può ammetterne una sola), oppure il flusso non è compatibile con il lettore di sistema (serve HLS o MP4). Chiudi altri dispositivi o trasmissioni e riprova, o usa il lettore normale sull'iPhone."
            }
            if !message.isEmpty { t += "\n\(message)" }
            if let d = diagnostic { t += "\n\(d)" }
            errorText = t
            return
        }
        let single = AppState.current?.userInfo?.maxConnections == 1
        let busy = [403, 429, 458, 503, 509].contains(status ?? 0) || (status == nil && single)
        serverBusy = busy
        let n = attempt + 1
        waitingText = busy ? "Attendo che il server liberi la connessione… (tentativo \(n))"
                           : "Il flusso si è fermato: riaggancio… (tentativo \(n))"
        // Film: si riparte dal punto raggiunto. Diretta (durata indefinita): dal bordo live.
        let liveItem = player.currentItem?.duration.isIndefinite ?? true
        let pos = currentSeconds
        if !liveItem && pos > 5 { currentStart = pos }
        let resume = currentStart
        // Il server impiega 10–40 s a liberare la connessione: inutile insistere ogni 4 s.
        let delay: UInt64 = attempt <= 1 ? 8_000_000_000 : 12_000_000_000
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, AirPlayPlaybackModel.active === self else { return }
            self.retryTask = nil
            self.load(url, startSeconds: resume)
        }
    }

    // MARK: sorveglianza degli stalli

    /// Una diretta che perde playlist o segmenti spesso NON va in errore: il lettore resta
    /// "in attesa" all'infinito e sulla TV l'immagine resta ferma. Dopo 25 s di attesa
    /// continua si ricarica il flusso.
    private var watchdog: Timer?
    private var waitingSince: Date?

    private func startWatchdog() {
        guard watchdog == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.watchdogTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
        waitingSince = nil
    }

    private func watchdogTick() {
        guard player.currentItem != nil, retryTask == nil, errorText == nil,
              player.timeControlStatus == .waitingToPlayAtSpecifiedRate else {
            waitingSince = nil
            return
        }
        let since = waitingSince ?? Date()
        waitingSince = since
        guard Date().timeIntervalSince(since) > 25 else { return }
        waitingSince = nil
        handleFailure(message: "Flusso fermo da 25 s", item: player.currentItem)
    }

    // MARK: tempo in background durante i tentativi

    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    private func holdBackground(_ on: Bool) {
        if on, bgTask == .invalid {
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "airplay-riprova") { [weak self] in
                Task { @MainActor in self?.holdBackground(false) }
            }
        } else if !on, bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    // MARK: interruzioni (chiamate, Siri, sveglie)

    private var interruptionObserver: NSObjectProtocol?

    /// Finita una chiamata (o Siri) la trasmissione riprende da sola: altrimenti la TV
    /// resterebbe in pausa, e a iPhone bloccato sembrerebbe un altro blocco.
    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            let optRaw = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let resume = AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume)
            Task { @MainActor in self?.interruptionEnded(shouldResume: resume) }
        }
    }

    private func interruptionEnded(shouldResume: Bool) {
        guard let item = player.currentItem, errorText == nil,
              shouldResume || player.isExternalPlaybackActive else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        // Diretta: dopo una pausa lunga si torna al bordo live.
        if item.duration.isIndefinite, let r = item.seekableTimeRanges.last?.timeRangeValue {
            player.seek(to: r.end)
        }
        player.play()
    }

    func stop() {
        retryTask?.cancel(); retryTask = nil
        healthyTask?.cancel(); healthyTask = nil
        stopWatchdog()
        removeRouteObserver()
        pending = nil
        awaitingRoute = false
        if let o = interruptionObserver {
            NotificationCenter.default.removeObserver(o)
            interruptionObserver = nil
        }
        clearItemObservers()
        failureSeriesStart = nil
        currentURL = nil
        waitingText = nil
        serverBusy = false
        diagnostic = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let t = timeObserver { player.removeTimeObserver(t); timeObserver = nil }
        onUpdate = nil
        if AirPlayPlaybackModel.active === self { AirPlayPlaybackModel.active = nil }
        holdBackground(false)
        ScreenWake.keepAwake(false, by: wakeHolder)
        DownloadManager.shared.endPlayback(wakeHolder)
    }

    /// Pubblica avanzamento, durata e play/pausa (modalità Picture in Picture).
    func trackTime() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600),
                                                      queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshTime() }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshTime() }
        })
    }

    private func refreshTime() {
        isPlaying = player.timeControlStatus != .paused
        elapsed = currentSeconds
        let d = player.currentItem?.duration.seconds ?? 0
        duration = d.isFinite && d > 0 ? d : 0
        onUpdate?()
    }

    func togglePlay() {
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func skip(_ seconds: Double) {
        seek(to: currentSeconds + seconds)
    }

    func seek(to seconds: Double) {
        var target = max(0, seconds)
        if duration > 0 { target = min(target, duration) }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// Timer di spegnimento: volume a zero in `seconds` secondi (solo il volume di
    /// questo lettore, non quello di sistema), poi `completion`.
    func fadeOut(seconds: Double = 5, completion: @escaping @MainActor () -> Void) {
        guard player.timeControlStatus != .paused else { completion(); return }
        let startVolume = player.volume
        let steps = 25
        Task { @MainActor [weak self] in
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(seconds / Double(steps) * 1_000_000_000))
                self?.player.volume = startVolume * Float(steps - i) / Float(steps)
            }
            completion()
        }
    }
}

// MARK: - Picture in Picture

/// Modalità "Picture in Picture": VLC non sa fare PiP, quindi si passa al lettore di
/// sistema (AVPlayer) su un AVPlayerLayer con AVPictureInPictureController. Il PiP parte
/// appena possibile e, se lo si chiude, riparte da solo andando in background (scorrendo
/// a casa). "Torna all'app" dal PiP riporta qui a schermo intero; la X chiude questa
/// modalità e PlayerView riprende con VLC (come al ritorno da AirPlay).
struct PiPPlayerView: View {
    let url: URL
    let title: String
    let live: Bool
    var startSeconds: Double = 0
    let onClose: (Double) -> Void

    @StateObject private var model = AirPlayPlaybackModel()
    @StateObject private var pip = PiPCoordinator()
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var closed = false
    /// Il PiP è partito almeno una volta: dopo, se l'utente lo chiude, non si riapre da solo.
    @State private var pipStartedOnce = false

    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PiPLayerView(player: model.player, coordinator: pip)
                .ignoresSafeArea()

            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { toggleControls() }

            if pip.active {
                VStack(spacing: 10) {
                    Image(systemName: "pip").font(.system(size: 52))
                    Text("In riproduzione in Picture in Picture").font(.headline)
                }
                .foregroundStyle(.white.opacity(0.8))
                .allowsHitTesting(false)
            }

            if showControls || pip.active || !model.isPlaying {
                controls.transition(.opacity)
            }

            if let m = model.waitingText ?? pip.message {
                VStack {
                    Text(m)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 70)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .allowsHitTesting(false)
            }
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .alert("Non compatibile", isPresented: Binding(
            get: { model.errorText != nil },
            set: { if !$0 { model.errorText = nil } }
        )) {
            Button("OK") { close() }
        } message: {
            Text(model.errorText ?? "")
        }
        .onAppear {
            // Schermo acceso solo mentre il video va sull'iPhone (vedi AirPlayPlaybackModel).
            model.play(url, startSeconds: startSeconds)
            model.trackTime()
            registerNowPlaying()
            pip.requestStart()
            scheduleHide()
        }
        // Con una sola connessione il flusso parte dopo 10–40 s, quando la richiesta di
        // avvio del PiP ha già rinunciato: la si ripete appena il flusso è pronto.
        .onChange(of: model.waitingText) { w in
            if w == nil, !closed, !pip.active, !pipStartedOnce { pip.requestStart() }
        }
        .onChange(of: pip.active) { a in
            if a { pipStartedOnce = true }
        }
        .onDisappear {
            // Il blocco schermo e "In riproduzione" li gestisce PlayerView: qui VLC sta già ripartendo.
            hideTask?.cancel()
            pip.stop()
            model.stop()
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                circleButton("xmark", label: "Chiudi") { close() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(live ? "Diretta · lettore di sistema" : "Lettore di sistema")
                        .font(.caption2).foregroundStyle(.white.opacity(0.75))
                }
                .foregroundStyle(.white)
                .allowsHitTesting(false)
                Spacer()
                if pip.supported {
                    circleButton(pip.active ? "pip.exit" : "pip.enter",
                                 label: pip.active ? "Esci da Picture in Picture" : "Picture in Picture") {
                        pip.toggle()
                    }
                }
                AirPlayRouteButton()
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            Spacer()

            HStack(spacing: 44) {
                if !live {
                    Button { model.skip(-10); scheduleHide() } label: { Image(systemName: "gobackward.10") }
                        .accessibilityLabel("Indietro di 10 secondi")
                }
                Button { model.togglePlay(); scheduleHide() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 46))
                        .frame(width: 64, height: 64)
                }
                .accessibilityLabel(model.isPlaying ? "Pausa" : "Riproduci")
                if !live {
                    Button { model.skip(30); scheduleHide() } label: { Image(systemName: "goforward.30") }
                        .accessibilityLabel("Avanti di 30 secondi")
                }
            }
            .font(.title)
            .foregroundStyle(.white)
            .shadow(radius: 6)

            Spacer()

            if !live && model.duration > 0 {
                HStack(spacing: 10) {
                    Text(Self.clock(model.elapsed)).font(.caption).monospacedDigit()
                    Slider(value: Binding(
                        get: { min(model.elapsed, model.duration) },
                        set: { model.seek(to: $0) }
                    ), in: 0...model.duration, onEditingChanged: { editing in
                        if !editing { scheduleHide() }
                    })
                    .tint(.white)
                    Text("-" + Self.clock(max(0, model.duration - model.elapsed)))
                        .font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            } else if live {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("DIRETTA").font(.caption2).bold()
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .allowsHitTesting(false)
            }
        }
        .background(
            LinearGradient(colors: [.black.opacity(0.65), .clear, .clear, .black.opacity(0.7)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }

    private func circleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }

    private func toggleControls() {
        showControls.toggle()
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled && model.isPlaying { showControls = false }
        }
    }

    /// Schermata di blocco / Centro di Controllo mentre suona il lettore di sistema
    /// (con AVPlayerLayer iOS non pubblica nulla da solo).
    private func registerNowPlaying() {
        let m = model
        var c = NowPlayingService.Commands(
            play: { Task { @MainActor in m.player.play() } },
            pause: { Task { @MainActor in m.player.pause() } },
            toggle: { Task { @MainActor in m.togglePlay() } }
        )
        if !live {
            c.skip = { secs in Task { @MainActor in m.skip(secs) } }
            c.seek = { secs in Task { @MainActor in m.seek(to: secs) } }
        }
        NowPlayingService.shared.activate(c)
        let t = title, lv = live
        model.onUpdate = { [weak m] in
            guard let m else { return }
            NowPlayingService.shared.update(
                title: t, subtitle: lv ? "Diretta" : nil, live: lv,
                elapsed: m.elapsed, duration: m.duration,
                playing: m.isPlaying, rate: 1, artworkURL: nil)
        }
    }

    /// Chi la mostra (PlayerView) la toglie dallo schermo in `onClose` e riprende con VLC.
    private func close() {
        guard !closed else { return }
        closed = true
        let secs = model.currentSeconds
        pip.stop()
        model.stop()
        // PlayerView ri-registra subito i comandi di VLC in onClose.
        NowPlayingService.shared.deactivate()
        onClose(secs)
    }

    private static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.isFinite ? seconds : 0))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Vista UIKit il cui layer è un AVPlayerLayer (serve ad AVPictureInPictureController).
final class PiPLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PiPLayerView: UIViewRepresentable {
    let player: AVPlayer
    let coordinator: PiPCoordinator

    func makeUIView(context: Context) -> PiPLayerUIView {
        let v = PiPLayerUIView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        coordinator.attach(v.playerLayer)
        return v
    }
    func updateUIView(_ uiView: PiPLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
}

/// Gestisce AVPictureInPictureController: avvio appena il PiP è possibile, avvio
/// automatico andando in background, ritorno a schermo intero ("Torna all'app").
final class PiPCoordinator: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var active = false
    @Published private(set) var message: String?
    let supported = AVPictureInPictureController.isPictureInPictureSupported()

    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var wantsStart = false
    private var giveUpWork: DispatchWorkItem?
    private var messageWork: DispatchWorkItem?

    func attach(_ layer: AVPlayerLayer) {
        guard supported, controller == nil else { return }
        let made: AVPictureInPictureController? = AVPictureInPictureController(playerLayer: layer)
        guard let c = made else { return }
        c.delegate = self
        // Scorrendo a casa (app in background) il PiP parte da solo.
        c.canStartPictureInPictureAutomaticallyFromInline = true
        controller = c
        possibleObservation = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.startIfWanted() }
        }
    }

    /// Avvia il PiP appena il flusso è pronto (entro 10 s, altrimenti resta il pulsante).
    func requestStart() {
        guard supported else {
            show("Picture in Picture non disponibile su questo dispositivo")
            return
        }
        wantsStart = true
        startIfWanted()
        giveUpWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wantsStart else { return }
            self.wantsStart = false
            self.show("Picture in Picture non ancora pronto: tocca il pulsante PiP")
        }
        giveUpWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    func toggle() {
        guard let c = controller else {
            show("Picture in Picture non disponibile")
            return
        }
        if c.isPictureInPictureActive {
            c.stopPictureInPicture()
        } else if c.isPictureInPicturePossible {
            c.startPictureInPicture()
        } else {
            requestStart()
        }
    }

    func stop() {
        wantsStart = false
        giveUpWork?.cancel(); giveUpWork = nil
        messageWork?.cancel(); messageWork = nil
        if let c = controller, c.isPictureInPictureActive { c.stopPictureInPicture() }
    }

    private func startIfWanted() {
        guard wantsStart, let c = controller, c.isPictureInPicturePossible,
              !c.isPictureInPictureActive,
              UIApplication.shared.applicationState == .active else { return }
        wantsStart = false
        giveUpWork?.cancel(); giveUpWork = nil
        c.startPictureInPicture()
    }

    private func show(_ text: String) {
        message = text
        messageWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.message = nil }
        messageWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    // MARK: AVPictureInPictureControllerDelegate

    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        DispatchQueue.main.async { self.active = true }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        DispatchQueue.main.async { self.active = false }
    }

    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async {
            self.active = false
            self.show("Impossibile avviare Picture in Picture")
        }
    }

    /// "Torna all'app" dal riquadro: la vista a schermo intero è ancora qui sotto.
    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

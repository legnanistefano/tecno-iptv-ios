import SwiftUI
import AVFoundation
import MobileVLCKit

/// Traccia audio/sottotitoli esposta da VLC (id = indice VLC, -1 = disattiva).
struct VLCTrackOption: Identifiable, Hashable {
    let id: Int32
    let name: String
}

/// Formato video: Adatta (bande nere), Riempi (ritaglia), 16:9, 4:3, 1:1.
enum VideoFit: Int, CaseIterable {
    case fit, fill, r16x9, r4x3, original

    var label: String {
        switch self {
        case .fit: return "Adatta"
        case .fill: return "Riempi"
        case .r16x9: return "16:9"
        case .r4x3: return "4:3"
        case .original: return "1:1"
        }
    }
    var next: VideoFit { VideoFit(rawValue: rawValue + 1) ?? .fit }
}

/// Dimensione dei sottotitoli (percentuale passata a VLC con `:sub-text-scale`).
enum SubtitleSize: Int, CaseIterable, Identifiable {
    case small = 75, normal = 100, large = 135, xlarge = 170

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .small: return "Piccoli"
        case .normal: return "Normali"
        case .large: return "Grandi"
        case .xlarge: return "Molto grandi"
        }
    }
}

/// Dati tecnici del flusso in riproduzione (pannello "Info flusso").
struct StreamInfo: Equatable {
    var kind = ""                  // "Diretta" / "On demand"
    var state = ""                 // in riproduzione, buffering…
    var resolution: String?
    var frameRate: String?
    var videoCodec: String?
    var audio: String?
    var bitrate: String?
    var lostPictures = 0
    var diag: String?              // diretta: tentativi, ultimo stato di VLC e da quanto
}

/// Chiama la funzione una volta sola (callback di fine registrazione: arriva
/// dal delegato di VLC oppure, se VLC tace, allo scadere dell'attesa).
private final class OnceCallback {
    private var fn: ((String?) -> Void)?
    init(_ fn: @escaping (String?) -> Void) { self.fn = fn }
    func call(_ path: String?) {
        let f = fn
        fn = nil
        f?(path)
    }
}

/// Lettore basato su libVLC (MobileVLCKit): riproduce QUALSIASI formato/codec IPTV
/// — MPEG-TS, HLS, HEVC, MKV, AVI — come faceva l'app Android.
/// Gestisce: riconnessione automatica, opzioni diverse per diretta/VOD,
/// tracce audio e sottotitoli, formato video, cambio canale istantaneo.
final class VLCController: NSObject, ObservableObject {

    // >>> onda5-player
    /// Lettore libVLC. Con "Volume uniforme" attivo nasce con il compressore audio
    /// (vedi `VLCController.makePlayer(normalize:)`): vale dalla prossima apertura del lettore.
    let player: VLCMediaPlayer
    /// Il lettore è nato con il filtro compressore attivo (opzione dell'istanza libVLC).
    private let compressorInInstance: Bool
    /// Modalità "Solo audio": traccia video spenta (indice -1), si mantiene cambiando canale.
    @Published private(set) var audioOnly = false
    /// Traccia video attiva prima del "Solo audio" (per riaccenderla).
    private var audioOnlySavedTrack: Int32?
    /// Sottotitolo esterno scaricato (OpenSubtitles) e flusso a cui appartiene:
    /// rimesso come `:sub-file` quando il media viene ricreato (riconnessione).
    private var externalSubtitle: (file: URL, source: URL)?
    // <<< onda5-player

    @Published var buffering = true
    @Published var playing = false
    @Published var position: Double = 0      // 0...1
    @Published var elapsed = "0:00"
    @Published var remaining = ""
    @Published var seekable = false
    @Published var failed = false
    @Published var reconnecting = false
    @Published var fit: VideoFit = VideoFit(rawValue: UserDefaults.standard.integer(forKey: "videoFit")) ?? .fit
    @Published var audioTracks: [VLCTrackOption] = []
    @Published var subtitleTracks: [VLCTrackOption] = []
    @Published var currentAudioIndex: Int32 = -1
    @Published var currentSubtitleIndex: Int32 = -1

    // Velocità e sincronia: tornano ai valori normali a ogni nuovo contenuto.
    @Published private(set) var rate: Float = 1
    @Published private(set) var audioDelayMs = 0
    @Published private(set) var subtitleDelayMs = 0
    @Published private(set) var subtitleSize: SubtitleSize = VLCController.savedSubtitleSize

    /// Registrazione della diretta in corso.
    @Published private(set) var recording = false

    // Pausa della diretta (differita).
    /// L'utente ha messo in pausa la diretta: il flusso resta aperto, niente riconnessioni.
    @Published private(set) var livePaused = false
    /// Secondi accumulati dietro la diretta nelle pause già riprese (esclusa quella in corso).
    @Published private(set) var behindLive: TimeInterval = 0

    /// (secondi trascorsi, durata) per salvare la ripresa visione (solo on-demand).
    var onTick: ((Double, Double) -> Void)?
    /// Fine VERA di un contenuto on-demand (non le interruzioni che fanno riconnettere).
    var onEnded: (() -> Void)?
    /// Registrazione chiusa da VLC senza richiesta dell'utente (flusso caduto, cambio
    /// contenuto…): riceve il percorso del file prodotto, se noto.
    var onRecordingStopped: ((String?) -> Void)?
    /// Chiave di ripresa del contenuto attuale (cambia passando all'episodio successivo).
    var resumeKey: String?
    /// Diretta in differita persa (il server ha chiuso la connessione durante la pausa,
    /// o il flusso non riparte): riceve i secondi di ritardo da recuperare. Chi la imposta
    /// sceglie se riprendere dall'archivio (catchup) o tornare alla diretta; se è nil
    /// il controller torna da solo alla diretta.
    var onTimeshiftLost: ((TimeInterval) -> Void)?

    private var startMs: Int32 = 0
    private var didResume = false
    private(set) var sourceURL: URL?
    private var isLive = false
    private var userStopped = false       // true quando l'utente chiude il player
    /// Stava suonando quando è arrivata una chiamata (o Siri, una sveglia): riprende alla fine.
    private var resumeAfterInterruption = false
    private var isRestarting = false      // ignora il .stopped generato da noi
    /// Tentativi di riconnessione della serie in corso (anche per "Riconnessione… (n)").
    @Published private(set) var retryCount = 0
    /// On demand: 9 tentativi (attese 1,2,4,8,8,8,8,8,8 s ≈ 55 s più i tentativi):
    /// coprono i ~40 s in cui il server tiene la connessione dopo una diretta HLS
    /// (abbonamenti con una sola connessione: film o archivio subito dopo un canale).
    private let maxRetries = 9
    /// Diretta: tentativi ravvicinati per ~1 minuto. Il server a volte tiene occupato
    /// per qualche secondo un canale appena chiuso (es. multischermo → schermo intero).
    let maxLiveRetries = 20
    private var lastSeconds: Double = 0
    private var retryWork: DispatchWorkItem?
    private var retryScheduled = false    // un tentativo è già in coda: Error+Stopped contano una volta sola
    private weak var videoView: UIView?
    private var endedFired = false        // la fine del contenuto è già stata segnalata
    private var recordingCompletion: ((String?) -> Void)?
    private var inBackground = false
    private var savedVideoTrack: Int32?   // traccia video spenta mentre l'app è in background
    private var pauseStarted: Date?       // inizio della pausa della diretta in corso
    private var droppedWhilePaused = false // il flusso è caduto (o è stato chiuso) durante la pausa
    private var resumedAt: Date?          // ripresa dopo una pausa della diretta
    private var lastProgressAt = Date.distantPast // ultimo avanzamento del tempo segnalato da VLC
    private var resumeWatch: DispatchWorkItem?
    private var fadeToken = 0             // dissolvenza del volume in corso (timer di spegnimento)

    /// Superficie su cui VLC disegna: sempre la stessa per tutta la vita del lettore
    /// (libVLC 3 legge `drawable` solo quando crea l'uscita video). Si sposta da un
    /// contenitore all'altro (riquadro ↔ schermo intero), come fa VLC per iOS.
    private lazy var surface: UIView = {
        let v = UIView(frame: .zero)
        v.backgroundColor = .black
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.isUserInteractionEnabled = false
        return v
    }()

    // Sorveglianza della diretta: un tentativo che non avanza viene ritentato.
    private var watchTimer: Timer?
    private var attemptStartedAt = Date.distantPast
    private var attemptProgressAt: Date?          // primo avanzamento del tentativo attuale
    private var dropStartedAt: Date?              // inizio della serie di riconnessioni
    private let liveOpenTimeout: TimeInterval = 15
    private let liveStallTimeout: TimeInterval = 20
    private let liveReconnectWindow: TimeInterval = 90
    private var lastStateName = "—"
    private var lastStateAt = Date()

    private static var savedSubtitleSize: SubtitleSize {
        SubtitleSize(rawValue: UserDefaults.standard.integer(forKey: "subtitleScale")) ?? .normal
    }

    // >>> onda5-fix
    /// `normalizeAudio`: istanza libVLC propria con il compressore ("Volume uniforme").
    /// Solo lo schermo intero la chiede: riquadri del multischermo e anteprime (muti)
    /// restano sull'istanza condivisa, più leggera.
    init(normalizeAudio: Bool) {
        let made = VLCController.makePlayer(normalize: normalizeAudio)
        player = made.player
        compressorInInstance = made.compressor
        super.init()
        player.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    /// Chiamate, Siri, sveglie: iOS disattiva la sessione audio e l'uscita di libVLC si
    /// ferma. Alla fine si riattiva la sessione e si riprende (la diretta si riaggancia:
    /// dopo una chiamata il flusso è fermo da troppo). Durante l'interruzione la
    /// sorveglianza della diretta è spenta, così il blocco non conta come caduta.
    @objc private func audioInterrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let optRaw = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
        let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.userStopped, self.player.media != nil else { return }
            switch type {
            case .began:
                self.resumeAfterInterruption = self.player.isPlaying || self.buffering
                if self.resumeAfterInterruption { self.stopWatchdog() }
            case .ended:
                guard self.resumeAfterInterruption else { return }
                self.resumeAfterInterruption = false
                VLCController.activateAudioSession()
                if self.isLive && !self.livePaused {
                    // Senza "riprendi" (es. app musicale partita dopo): diretta in pausa
                    // (differita), si riprende con Play.
                    if shouldResume { self.retryNow() } else { self.pause() }
                } else if shouldResume {
                    self.player.play()
                }
            @unknown default:
                break
            }
        }
    }

    override convenience init() {
        self.init(normalizeAudio: false)
    }
    // <<< onda5-fix

    deinit { watchTimer?.invalidate() }

    /// Prepara la sessione audio (playback + schermo bloccato).
    static func activateAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    // MARK: - caricamento

    func configure(url: URL, startSeconds: Double, live: Bool) {
        sourceURL = url
        isLive = live
        startMs = Int32(max(0, startSeconds) * 1000)
        lastSeconds = live ? 0 : max(0, startSeconds)
        didResume = false
        userStopped = false
        retryCount = 0
        dropStartedAt = nil
        retryScheduled = false
        failed = false
        reconnecting = false
        buffering = true
        endedFired = false
        savedVideoTrack = nil
        audioOnlySavedTrack = nil      // onda5-player: indici delle tracce validi solo per il media precedente
        resetTimeshift()
        player.media = makeMedia(url: url, live: live)
        beginAttempt()
    }

    /// Cambio canale (zapping) o episodio: riusa lo stesso player, niente schermo nero lungo.
    /// Velocità e ritardi tornano ai valori normali (nuovo contenuto), salvo `resetTuning: false`
    /// (stesso canale riaperto: ritorno alla diretta o passaggio all'archivio).
    func switchTo(url: URL, live: Bool, startSeconds: Double = 0, resetTuning reset: Bool = true) {
        retryWork?.cancel(); retryWork = nil
        if recording { interruptRecording() }
        isRestarting = true          // il .stopped qui sotto non è una caduta
        player.stop()
        audioTracks = []; subtitleTracks = []
        position = 0; elapsed = "0:00"; remaining = ""
        lastSeconds = 0
        if reset { resetTuning() }
        configure(url: url, startSeconds: startSeconds, live: live)
        player.play()
    }

    /// "Riprova" manuale dopo un errore (o ritorno dalla modalità AirPlay).
    func retryNow(at seconds: Double? = nil) {
        guard let url = sourceURL else { return }
        let resume = isLive ? 0 : (seconds ?? lastSeconds)
        retryWork?.cancel(); retryWork = nil
        if recording { interruptRecording() }
        isRestarting = true
        player.stop()
        configure(url: url, startSeconds: resume, live: isLive)
        player.play()
    }

    private func makeMedia(url: URL, live: Bool) -> VLCMedia {
        let m = VLCMedia(url: url)
        if live {
            m.addOption(":network-caching=2500")
            m.addOption(":live-caching=2500")
            m.addOption(":clock-jitter=0")        // PCR ballerini dei flussi IPTV
            m.addOption(":clock-synchro=0")
            m.addOption(":http-reconnect")
            m.addOption(":adaptive-logic=rate")   // HLS: bitrate sostenibile
            // Differita di libVLC 3 (es_out timeshift): quando la sorgente non si può
            // mettere in pausa (UDP/RTP delle liste M3U…) VLC continua a leggere e salva
            // il flusso in file temporanei qui, così la pausa riprende dallo stesso punto.
            // I flussi HTTP invece si mettono in pausa smettendo di leggere: il server
            // trattiene i dati finché non chiude la connessione (gestito in resumeLive).
            m.addOption(":input-timeshift-path=\(NSTemporaryDirectory())")
        } else {
            m.addOption(":network-caching=5000")  // VOD: buffer ampio, seek fluido
            m.addOption(":file-caching=5000")
            m.addOption(":http-reconnect")
        }
        if subtitleSize != .normal {
            m.addOption(":sub-text-scale=\(subtitleSize.rawValue)")
        }
        // >>> onda5-player
        // Volume uniforme: se l'istanza libVLC è nata senza il compressore (impostazione
        // attivata dopo l'apertura del lettore) si prova anche come opzione del media.
        // In libVLC 3 l'uscita audio legge "audio-filter" dal lettore, non dal media:
        // l'opzione può essere ignorata, ma non fa danni (un modulo assente viene saltato).
        if !compressorInInstance && VLCController.audioNormalizeEnabled {
            m.addOption(":audio-filter=compressor")
        }
        // Sottotitolo scaricato per questo stesso flusso: resta anche dopo una riconnessione.
        if let ext = externalSubtitle, ext.source == url {
            m.addOption(":sub-file=\(ext.file.path)")
        }
        // <<< onda5-player
        return m
    }

    /// Mette la superficie del lettore dentro `host` (la sposta se era altrove).
    /// Il `drawable` di VLC resta sempre la stessa superficie: così il video segue
    /// il lettore quando passa dal riquadro allo schermo intero e ritorno.
    func attach(_ host: UIView) {
        if surface.superview !== host {
            surface.removeFromSuperview()
            surface.frame = host.bounds
            host.addSubview(surface)
        }
        if player.drawable == nil { player.drawable = surface }
        videoView = host
    }
    /// Play/pausa: sulla diretta la pausa è una differita (riprende dallo stesso punto).
    func play() {
        if isLive && livePaused { resumeLive(); return }
        player.play()
    }
    func pause() {
        if isLive { pauseLive(); return }
        player.pause()
    }
    func toggle() {
        if isLive && livePaused { resumeLive(); return }
        player.isPlaying ? pause() : play()
    }

    /// Stop "pulito" voluto dall'utente: niente riconnessioni dopo.
    func stop() {
        userStopped = true
        retryWork?.cancel(); retryWork = nil
        retryScheduled = false
        reconnecting = false
        resumeWatch?.cancel(); resumeWatch = nil
        stopWatchdog()
        if recording { interruptRecording() }
        player.stop()
    }

    func seek(fraction f: Double) {
        player.position = Float(min(max(f, 0), 1))
    }
    func skip(_ seconds: Int32) {
        let cur = player.time.intValue
        player.time = VLCTime(int: max(0, cur + seconds * 1000))
    }
    /// Salto a un punto preciso (barra della schermata di blocco).
    func seek(seconds: Double) {
        player.time = VLCTime(int: Int32(max(0, seconds) * 1000))
    }
    var currentSeconds: Double { Double(player.time.intValue) / 1000.0 }
    /// Durata totale (0 se sconosciuta, es. diretta).
    var durationSeconds: Double {
        guard let ms = player.media?.length.intValue, ms > 0 else { return 0 }
        return Double(ms) / 1000.0
    }

    // MARK: - riconnessione automatica (VOD: backoff 1,2,4,8,8,8,8,8,8 s; diretta: 1,2,3,3… s per ~1 min)

    private func handlePossibleDrop() {
        // Il flusso è caduto: la registrazione in corso si chiude qui (file salvato).
        if recording { interruptRecording() }
        // Diretta in pausa: nessuna riconnessione (riaprirebbe il canale in diretta).
        if livePaused {
            droppedWhilePaused = true
            buffering = false
            return
        }
        // Caduta mentre si guarda in differita: riconnettersi porterebbe alla diretta
        // senza dirlo. Decide chi guarda (archivio del canale o diretta con avviso).
        if isLive, behindLive > 0, !userStopped {
            let behind = behindLive
            resumeWatch?.cancel(); resumeWatch = nil
            behindLive = 0            // riconnettendosi si torna comunque alla diretta
            if let lost = onTimeshiftLost {
                reconnecting = false
                lost(behind)
                return
            }
        }
        guard !userStopped, !retryScheduled, let url = sourceURL else { return }
        if retryCount == 0 { dropStartedAt = Date() }
        let windowOver = isLive && (dropStartedAt.map { Date().timeIntervalSince($0) > liveReconnectWindow } ?? false)
        guard retryCount < (isLive ? maxLiveRetries : maxRetries), !windowOver else {
            reconnecting = false
            buffering = false
            failed = true
            stopWatchdog()
            // Un tentativo ancora appeso (apertura senza risposta) tiene la connessione: chiudilo.
            let st = player.state
            if player.media != nil, st != .stopped, st != .error, st != .ended {
                isRestarting = true
                player.stop()
            }
            return
        }
        retryCount += 1
        // Tentativo ancora appeso (sorveglianza): chiudilo SUBITO, così durante l'attesa
        // prima del nuovo tentativo il server vede la connessione già libera.
        let st = player.state
        if player.media != nil, st != .stopped, st != .error, st != .ended {
            isRestarting = true
            player.stop()
        }
        reconnecting = true
        buffering = true
        failed = false
        let delay = isLive ? min(Double(retryCount), 3.0)
                           : min(pow(2.0, Double(retryCount - 1)), 8.0)
        let resumeMs = isLive ? Int32(0) : Int32(max(0, lastSeconds) * 1000)
        retryScheduled = true
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retryScheduled = false
            guard !self.userStopped else { return }
            self.isRestarting = true
            self.player.stop()
            self.startMs = resumeMs
            self.didResume = (resumeMs == 0)
            self.savedVideoTrack = nil
            self.player.media = self.makeMedia(url: url, live: self.isLive)
            self.player.play()
            self.beginAttempt()
        }
        retryWork?.cancel()
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - pausa della diretta (differita)

    /// Secondi dietro la diretta in questo istante (pausa in corso compresa).
    func secondsBehindLive(at now: Date = Date()) -> TimeInterval {
        guard isLive else { return 0 }
        var b = behindLive
        if let p = pauseStarted { b += max(0, now.timeIntervalSince(p)) }
        return b
    }

    /// Pausa della diretta. libVLC 3 (`libvlc_media_player_set_pause`) mette in pausa
    /// l'input se può (`canPause`), altrimenti lo FERMA: in quel caso lo chiudiamo noi
    /// e alla ripresa si recupera dall'archivio o si torna alla diretta.
    private func pauseLive() {
        guard !livePaused, !userStopped, player.media != nil else { return }
        resumeWatch?.cancel(); resumeWatch = nil
        livePaused = true
        pauseStarted = Date()
        if retryScheduled || reconnecting || failed {
            // Il flusso era già giù: non riaprirlo in pausa.
            retryWork?.cancel(); retryWork = nil
            retryScheduled = false
            reconnecting = false
            failed = false
            buffering = false
            droppedWhilePaused = true
            return
        }
        if player.canPause {
            player.pause()
        } else {
            droppedWhilePaused = true
            buffering = false
            player.stop()
        }
    }

    /// Ripresa dopo la pausa: dallo stesso punto se il flusso è ancora aperto.
    private func resumeLive() {
        guard livePaused else { player.play(); return }
        if let p = pauseStarted { behindLive += max(0, Date().timeIntervalSince(p)) }
        pauseStarted = nil
        livePaused = false
        if droppedWhilePaused || player.media == nil {
            droppedWhilePaused = false
            timeshiftLost()
            return
        }
        resumedAt = Date()
        player.play()
        attemptStartedAt = Date(); attemptProgressAt = nil
        // Se entro 10 s il tempo non riparte, il server ha chiuso la connessione
        // durante la pausa senza che VLC se ne accorgesse.
        let work = DispatchWorkItem { [weak self] in
            guard let self, let r = self.resumedAt else { return }
            self.resumeWatch = nil
            guard self.isLive, !self.livePaused, !self.userStopped, self.behindLive > 0,
                  self.lastProgressAt < r else { return }
            self.timeshiftLost()
        }
        resumeWatch?.cancel()
        resumeWatch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    /// La differita non si può riprendere: decide chi guarda, altrimenti torna alla diretta.
    private func timeshiftLost() {
        resumeWatch?.cancel(); resumeWatch = nil
        retryWork?.cancel(); retryWork = nil
        retryScheduled = false
        let behind = behindLive
        if let lost = onTimeshiftLost {
            lost(behind)
        } else {
            retryNow()      // riapre la diretta (configure azzera la differita)
        }
    }

    private func resetTimeshift() {
        livePaused = false
        behindLive = 0
        pauseStarted = nil
        droppedWhilePaused = false
        resumedAt = nil
        resumeWatch?.cancel(); resumeWatch = nil
    }

    // MARK: - sorveglianza della diretta (tentativo fermo in apertura o flusso bloccato)

    /// Nuovo tentativo di apertura: da qui si misura il tempo senza avanzamento.
    private func beginAttempt() {
        attemptStartedAt = Date()
        attemptProgressAt = nil
        guard isLive else { stopWatchdog(); return }
        guard watchTimer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.watchdogTick() }
        RunLoop.main.add(t, forMode: .common)
        watchTimer = t
    }

    private func stopWatchdog() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    /// libVLC 3 non ha timeout di lettura: un server che accetta la connessione e poi
    /// tace lascia l'input in "apertura" per sempre, senza Error/Stopped (restava su
    /// "Riconnessione…" all'infinito). Qui un tentativo fermo conta come una caduta.
    private func watchdogTick() {
        guard isLive, !userStopped, !livePaused, !failed, !retryScheduled,
              resumeWatch == nil, player.media != nil, player.state != .paused else { return }
        let now = Date()
        if let p = attemptProgressAt {
            guard now.timeIntervalSince(max(lastProgressAt, p)) > liveStallTimeout else { return }
        } else {
            guard now.timeIntervalSince(attemptStartedAt) > liveOpenTimeout else { return }
        }
        handlePossibleDrop()      // conta come tentativo: stop (interrompe l'input appeso) + riapertura
    }

    // MARK: - passaggio multischermo ↔ schermo intero

    /// Lettore avviato e non fermato.
    var isRunning: Bool { sourceURL != nil && !userStopped }

    /// Il lettore può passare a un'altra vista senza riaprire il flusso: diretta sana
    /// sullo stesso indirizzo, non in pausa/differita, non in registrazione.
    func canHandOver(url: URL?) -> Bool {
        guard let url, isLive, !userStopped, !failed, !livePaused, behindLive == 0, !recording else { return false }
        return sourceURL == url
    }

    /// Lettore del riquadro adottato dallo schermo intero: audio acceso, volume
    /// normale, formato video salvato. Limite noto: le opzioni "leggere" del riquadro
    /// (niente sottotitoli/televideo, HLS a risoluzione ridotta) restano finché non si
    /// cambia canale; riaprire lo stesso flusso è proprio ciò che il server rifiuta.
    func prepareForFullScreen() {
        setMultiViewMuted(false)
        restoreVolume()
        if player.isPlaying, player.currentAudioTrackIndex < 0, let i = firstAudioTrackIndex {
            setAudioTrack(i)
        }
        applyVideoFit(VideoFit(rawValue: UserDefaults.standard.integer(forKey: "videoFit")) ?? .fit)
        refreshTracks()
        // "Riempi" ritaglia in base alla vista: ricalcolalo quando lo schermo intero è disposto.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.fit == .fill, !self.userStopped else { return }
            self.applyVideoFit(.fill)
        }
    }

    // MARK: - dissolvenza (timer di spegnimento)

    /// Abbassa il volume di VLC fino a zero in `seconds` secondi, poi chiama `completion`
    /// (subito se non sta suonando). Il volume di sistema non viene toccato.
    func fadeOut(seconds: Double = 5, completion: @escaping () -> Void) {
        fadeToken += 1
        let token = fadeToken
        guard player.isPlaying, let audio = player.audio as VLCAudio? else {
            completion()
            return
        }
        let startVolume = audio.volume > 0 ? audio.volume : 100
        let steps = 25
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds * Double(i) / Double(steps)) { [weak self] in
                guard let self, self.fadeToken == token else { return }
                if let a = self.player.audio as VLCAudio? {
                    a.volume = Int32(Double(startVolume) * Double(steps - i) / Double(steps))
                }
            }
        }
        // Fuori dal controllo di `self`: la chiusura arriva anche se il player sparisce prima.
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.05) { completion() }
    }

    /// Volume di VLC al valore normale (dopo una dissolvenza).
    func restoreVolume() {
        fadeToken += 1
        if let a = player.audio as VLCAudio? { a.volume = 100 }
    }

    // MARK: - formato video

    func applyVideoFit(_ f: VideoFit) {
        fit = f
        UserDefaults.standard.set(f.rawValue, forKey: "videoFit")
        // "" = valore predefinito per libVLC (aspect/crop della sorgente).
        setAspect("")
        setCrop("")
        player.scaleFactor = 0
        switch f {
        case .fit: break
        case .fill: setCrop(viewAspectString())
        case .r16x9: setAspect("16:9")
        case .r4x3: setAspect("4:3")
        case .original: player.scaleFactor = 1.0
        }
    }
    func cycleFit() { applyVideoFit(fit.next) }
    func toggleFillFit() { applyVideoFit(fit == .fill ? .fit : .fill) }

    private func viewAspectString() -> String {
        let s = videoView?.bounds.size ?? .zero
        let w = max(1, Int(s.width.rounded())), h = max(1, Int(s.height.rounded()))
        return "\(w):\(h)"
    }
    // libVLC copia la stringa: il puntatore serve valido solo durante l'assegnazione.
    private func setAspect(_ value: String) {
        value.withCString { player.videoAspectRatio = UnsafeMutablePointer(mutating: $0) }
    }
    private func setCrop(_ value: String) {
        value.withCString { player.videoCropGeometry = UnsafeMutablePointer(mutating: $0) }
    }

    // MARK: - tracce audio / sottotitoli

    /// Le tracce esistono solo dopo .playing (gli ES arrivano dopo l'apertura).
    func refreshTracks() {
        let aNames = (player.audioTrackNames as? [String]) ?? []
        let aIdx = (player.audioTrackIndexes as? [NSNumber]) ?? []
        audioTracks = zip(aNames, aIdx).map { VLCTrackOption(id: $0.1.int32Value, name: $0.0) }

        let sNames = (player.videoSubTitlesNames as? [String]) ?? []
        let sIdx = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        subtitleTracks = zip(sNames, sIdx).map { VLCTrackOption(id: $0.1.int32Value, name: $0.0) }

        currentAudioIndex = player.currentAudioTrackIndex
        currentSubtitleIndex = player.currentVideoSubTitleIndex
    }
    func setAudioTrack(_ index: Int32) {
        player.currentAudioTrackIndex = index
        currentAudioIndex = index
    }
    func setSubtitle(_ index: Int32) {
        player.currentVideoSubTitleIndex = index
        currentSubtitleIndex = index
    }

    // MARK: - velocità e sincronia

    /// Velocità di riproduzione (solo on-demand).
    func setRate(_ r: Float) {
        guard !isLive else { return }
        rate = r
        player.rate = r
    }

    /// Ritardo audio in millisecondi (±5 s). VLC lo vuole in microsecondi.
    func setAudioDelay(ms: Int) {
        let v = min(max(ms, -5000), 5000)
        audioDelayMs = v
        player.currentAudioPlaybackDelay = v * 1000
    }

    /// Ritardo sottotitoli in millisecondi (±10 s). VLC lo vuole in microsecondi.
    func setSubtitleDelay(ms: Int) {
        let v = min(max(ms, -10000), 10000)
        subtitleDelayMs = v
        player.currentVideoSubTitleDelay = v * 1000
    }

    /// Dimensione sottotitoli: è un'opzione del media, quindi il video riparte
    /// dallo stesso punto per applicarla.
    func setSubtitleSize(_ s: SubtitleSize) {
        guard s != subtitleSize else { return }
        subtitleSize = s
        UserDefaults.standard.set(s.rawValue, forKey: "subtitleScale")
        guard sourceURL != nil, !userStopped else { return }
        retryNow(at: isLive ? nil : currentSeconds)
    }

    private func resetTuning() {
        rate = 1
        audioDelayMs = 0
        subtitleDelayMs = 0
        player.rate = 1
    }

    /// Ogni nuovo input di VLC riparte con ritardi e velocità predefiniti:
    /// ri-applica quelli scelti (es. dopo una riconnessione).
    private func applyTuning() {
        if !isLive, player.rate != rate { player.rate = rate }
        if audioDelayMs != 0 { player.currentAudioPlaybackDelay = audioDelayMs * 1000 }
        if subtitleDelayMs != 0 { player.currentVideoSubTitleDelay = subtitleDelayMs * 1000 }
    }

    // MARK: - registrazione della diretta

    /// Avvia la registrazione: VLC scrive nella cartella indicata un file con un
    /// nome suo ("vlc-record-…"), che viene rinominato quando si ferma.
    func startRecording(in directory: URL) -> Bool {
        guard !recording, player.media != nil, !userStopped else { return false }
        // onda5-fix: senza traccia video il file registrato perderebbe il video.
        if audioOnly { setAudioOnly(false) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ok = player.startRecording(atPath: directory.path)
        recording = ok
        return ok
    }

    /// Ferma la registrazione. `completion` riceve il percorso del file scritto da VLC
    /// (o nil se VLC non lo comunica entro 2,5 s: chi chiama cerca nella cartella).
    func stopRecording(completion: @escaping (String?) -> Void) {
        guard recording else { completion(nil); return }
        let once = OnceCallback(completion)
        recordingCompletion = { once.call($0) }
        recording = false
        _ = player.stopRecording()
        // Non dipende dalla vita del controller: arriva anche se il player si chiude.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { once.call(nil) }
    }

    private func interruptRecording() {
        let cb = onRecordingStopped
        stopRecording { path in cb?(path) }
    }

    // MARK: - background (schermo bloccato)

    /// Con lo schermo bloccato serve solo l'audio: spegne la decodifica video
    /// (come fa VLC per iOS), la riaccende al ritorno. Solo durante la riproduzione,
    /// come VLC per iOS: in pausa il fotogramma resta quando si torna nell'app.
    /// Durante una registrazione la traccia video resta attiva, altrimenti il file
    /// perderebbe il video.
    func enterBackground() {
        inBackground = true
        disableVideoForBackground()
    }

    func enterForeground() {
        inBackground = false
        // >>> onda5-player
        // "Solo audio": il video resta spento, la traccia salvata serve per riaccenderlo dopo.
        if audioOnly {
            if let t = savedVideoTrack, audioOnlySavedTrack == nil { audioOnlySavedTrack = t }
            savedVideoTrack = nil
            return
        }
        // <<< onda5-player
        if let t = savedVideoTrack {
            savedVideoTrack = nil
            player.currentVideoTrackIndex = t
        }
    }

    private func disableVideoForBackground() {
        guard inBackground, !userStopped, !recording, player.isPlaying, savedVideoTrack == nil, player.media != nil else { return }
        let t = player.currentVideoTrackIndex
        guard t >= 0 else { return }
        savedVideoTrack = t
        player.currentVideoTrackIndex = -1
    }

    // MARK: - info flusso

    /// Risoluzione, codec, bitrate… letti da VLC in questo momento.
    func streamInfo() -> StreamInfo {
        var info = StreamInfo()
        info.kind = isLive ? "Diretta" : "On demand"
        if failed { info.state = "Errore" }
        else if reconnecting { info.state = "Riconnessione…" }
        else if buffering { info.state = "Buffering…" }
        else { info.state = player.isPlaying ? "In riproduzione" : "In pausa" }

        let tracks = (player.media?.tracksInformation as? [[String: Any]]) ?? []
        func isType(_ t: [String: Any], _ type: String) -> Bool {
            (t[VLCMediaTracksInformationType] as? String) == type
        }
        let video = tracks.first { isType($0, VLCMediaTracksInformationTypeVideo) }
        let audios = tracks.filter { isType($0, VLCMediaTracksInformationTypeAudio) }
        let currentAudio = Int(player.currentAudioTrackIndex)
        let audio = audios.first { ($0[VLCMediaTracksInformationId] as? NSNumber)?.intValue == currentAudio } ?? audios.first

        // Risoluzione: quella del video in uscita, altrimenti quella dichiarata dalla traccia.
        var w = Int(player.videoSize.width), h = Int(player.videoSize.height)
        if (w <= 0 || h <= 0), let v = video {
            w = (v[VLCMediaTracksInformationVideoWidth] as? NSNumber)?.intValue ?? 0
            h = (v[VLCMediaTracksInformationVideoHeight] as? NSNumber)?.intValue ?? 0
        }
        if w > 0 && h > 0 {
            info.resolution = "\(w)×\(h) · \(Self.qualityLabel(width: w, height: h))"
        }

        if let v = video {
            if let cc = (v[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value {
                info.videoCodec = Self.codecName(cc)
            }
            let num = (v[VLCMediaTracksInformationFrameRate] as? NSNumber)?.doubleValue ?? 0
            let den = (v[VLCMediaTracksInformationFrameRateDenominator] as? NSNumber)?.doubleValue ?? 0
            if num > 0 && den > 0 {
                info.frameRate = Self.decimal(num / den, digits: 2) + " fps"
            }
        }

        if let a = audio {
            var parts: [String] = []
            if let cc = (a[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value {
                parts.append(Self.codecName(cc))
            }
            let ch = (a[VLCMediaTracksInformationAudioChannelsNumber] as? NSNumber)?.intValue ?? 0
            if ch > 0 { parts.append(Self.channelsLabel(ch)) }
            let hz = (a[VLCMediaTracksInformationAudioRate] as? NSNumber)?.doubleValue ?? 0
            if hz > 0 { parts.append(Self.decimal(hz / 1000, digits: 1) + " kHz") }
            if !parts.isEmpty { info.audio = parts.joined(separator: " · ") }
        }

        if let st = player.media?.statistics {
            // VLC misura in byte per microsecondo: × 8000 = kbit/s.
            var kbps = Double(st.inputBitrate) * 8000
            if kbps < 1 { kbps = Double(st.demuxBitrate) * 8000 }
            if kbps >= 1000 {
                info.bitrate = Self.decimal(kbps / 1000, digits: 1) + " Mbit/s"
            } else if kbps >= 1 {
                info.bitrate = "\(Int(kbps)) kbit/s"
            }
            info.lostPictures = Int(st.lostPictures)
        }
        if isLive {
            let s = Int(Date().timeIntervalSince(lastStateAt))
            info.diag = "tentativo \(retryCount)/\(maxLiveRetries) · \(lastStateName) da \(s) s"
        }
        return info
    }

    static func qualityLabel(width w: Int, height h: Int) -> String {
        if h >= 2000 || w >= 3800 { return "4K" }
        if h >= 1000 || w >= 1900 { return "Full HD" }
        if h >= 700 || w >= 1260 { return "HD" }
        return "SD"
    }

    private static func channelsLabel(_ n: Int) -> String {
        switch n {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(n) canali"
        }
    }

    /// Numero con la virgola, senza zeri finali inutili ("25", "29,97", "48").
    private static func decimal(_ v: Double, digits: Int) -> String {
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s.replacingOccurrences(of: ".", with: ",")
    }

    /// Codice FourCC di VLC (es. 'h264', 'mp4a') -> nome leggibile.
    static func codecName(_ fourcc: UInt32) -> String {
        let bytes = [fourcc & 0xff, (fourcc >> 8) & 0xff, (fourcc >> 16) & 0xff, (fourcc >> 24) & 0xff]
        let raw = String(bytes.compactMap { b -> Character? in
            (32...126).contains(b) ? Character(UnicodeScalar(UInt8(b))) : nil
        }).trimmingCharacters(in: .whitespaces)
        switch raw.lowercased() {
        case "h264", "avc1", "x264": return "H.264"
        case "hevc", "hvc1", "hev1", "h265": return "HEVC (H.265)"
        case "av01": return "AV1"
        case "vp90", "vp09": return "VP9"
        case "vp80", "vp08": return "VP8"
        case "mpgv", "mp2v", "mp1v": return "MPEG-2"
        case "mp4v": return "MPEG-4"
        case "mp4a", "aac": return "AAC"
        case "a52", "ac-3", "ac3": return "AC-3 (Dolby)"
        case "eac3": return "E-AC-3 (Dolby Digital+)"
        case "mpga", "mp3", "mp2a": return "MPEG audio"
        case "dts": return "DTS"
        case "opus": return "Opus"
        case "vorb": return "Vorbis"
        case "flac": return "FLAC"
        case "lpcm", "araw", "s16l", "s16b", "s24l": return "PCM"
        default: return raw.isEmpty ? "Sconosciuto" : raw.uppercased()
        }
    }
}

extension VLCController: VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification!) {
        // Lo stato va letto ADESSO: VLC manda gli eventi a raffica (Playing+Buffering,
        // Error+Stopped) e nel blocco differito si vedrebbe solo l'ultimo.
        let state = player.state
        let name: String = {
            switch state {
            case .opening: return "apertura"
            case .buffering: return "buffering"
            case .playing: return "in riproduzione"
            case .error: return "errore"
            case .stopped: return "fermo"
            case .ended: return "fine flusso"
            case .paused: return "pausa"
            default: return "stato \(state.rawValue)"
            }
        }()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lastStateName = name
            self.lastStateAt = Date()
            self.playing = self.player.isPlaying
            switch state {
            case .opening, .buffering:
                self.isRestarting = false
                // In pausa (differita) niente rotella: il pulsante play deve restare visibile.
                if !self.player.isPlaying && !self.livePaused { self.buffering = true }
            case .error:
                self.buffering = false
                if !self.userStopped { self.handlePossibleDrop() }
            case .stopped, .ended:
                if self.isRestarting { self.isRestarting = false; break }
                if self.userStopped { break }
                // Diretta in pausa: il server ha chiuso. Niente riconnessione ora,
                // se ne occupa la ripresa (archivio o ritorno alla diretta).
                if self.livePaused {
                    self.droppedWhilePaused = true
                    self.buffering = false
                    if self.recording { self.interruptRecording() }
                    break
                }
                // Diretta caduta -> riaggancia. VOD: è la fine vera solo se siamo
                // negli ultimi 30 s; prima è una connessione interrotta -> riprende da lì.
                let dur = self.durationSeconds
                let vodCut = !self.isLive && (self.reconnecting || (dur > 0 && self.lastSeconds < dur - 30))
                if self.isLive || vodCut {
                    self.handlePossibleDrop()
                } else if !self.endedFired {
                    // Fine vera del film/episodio (Ended e Stopped arrivano entrambi: una volta sola).
                    self.endedFired = true
                    self.onEnded?()
                }
            case .playing:
                self.buffering = false
                self.failed = false
                // I tentativi si azzerano solo quando il flusso avanza davvero (vedi
                // mediaPlayerTimeChanged): un flusso che parte e cade subito (o un file che
                // finisce prima della durata dichiarata) non deve riaprirsi all'infinito.
                self.reconnecting = false
                self.endedFired = false
                self.seekable = self.player.isSeekable
                self.applyTuning()
                if !self.didResume, self.startMs > 3000 {
                    self.player.time = VLCTime(int: self.startMs)
                }
                self.didResume = true
                // Prima del vout VLC ignora aspect/crop: ri-applica qui.
                self.applyVideoFit(self.fit)
                self.refreshTracks()
                self.applyAudioOnlyIfNeeded()      // onda5-player
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.refreshTracks()
                    self?.applyAudioOnlyIfNeeded()  // onda5-player: le tracce video arrivano dopo .playing
                    // Le tracce video arrivano dopo .playing: con lo schermo bloccato spegnile ora.
                    self?.disableVideoForBackground()
                }
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification!) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.buffering = false
            self.playing = self.player.isPlaying
            self.position = Double(self.player.position)
            self.elapsed = self.player.time.stringValue ?? "0:00"
            self.remaining = self.player.remainingTime?.stringValue ?? ""
            self.seekable = self.player.isSeekable
            self.lastSeconds = self.currentSeconds
            let now = Date()
            self.lastProgressAt = now
            if self.attemptProgressAt == nil { self.attemptProgressAt = now }
            if self.retryCount > 0 {
                // Diretta: tentativi azzerati dopo 15 s di avanzamento vero. Film: come prima.
                let liveOK = self.isLive && now.timeIntervalSince(self.attemptProgressAt ?? now) >= 15
                let vodOK = !self.isLive && self.currentSeconds > Double(self.startMs) / 1000 + 30
                if liveOK || vodOK { self.retryCount = 0; self.dropStartedAt = nil }
            }
            self.onTick?(self.currentSeconds, self.durationSeconds)
        }
    }

    /// VLC ha chiuso il file della registrazione (su nostra richiesta o perché
    /// l'input si è fermato).
    func mediaPlayer(_ player: VLCMediaPlayer, recordingStoppedAtPath path: String) {
        let p: String? = path.isEmpty ? nil : path
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let done = self.recordingCompletion {
                self.recordingCompletion = nil
                done(p)
            } else if self.recording {
                self.recording = false
                self.onRecordingStopped?(p)
            }
        }
    }
}

// >>> onda5-player
// MARK: - Solo audio, volume uniforme, sottotitoli esterni

extension VLCController {
    /// Chiave dell'impostazione "Volume uniforme" (Impostazioni › Audio).
    static let audioNormalizeKey = "audioNormalize"

    static var audioNormalizeEnabled: Bool {
        UserDefaults.standard.bool(forKey: audioNormalizeKey)
    }

    /// Crea il lettore libVLC. Con "Volume uniforme" attivo usa un'istanza libVLC propria
    /// con `--audio-filter=compressor` (compressore dinamico di VLC 3: abbassa i picchi,
    /// es. la pubblicità più forte del film). In libVLC 3 i filtri audio si leggono
    /// dall'oggetto lettore, quindi questa è la forma che funziona davvero; se il modulo
    /// non c'è, VLC lo salta e l'audio resta normale.
    /// Niente `normvol` in catena: sommato al compressore "pompa" il volume, e la lista
    /// di filtri con ":" dentro il valore di un'opzione è ambigua.
    static func makePlayer(normalize: Bool) -> (player: VLCMediaPlayer, compressor: Bool) {
        if normalize {
            return (VLCMediaPlayer(options: ["--audio-filter=compressor"]), true)
        }
        return (VLCMediaPlayer(), false)
    }

    /// Accende/spegne la modalità "Solo audio" senza riaprire il flusso.
    func setAudioOnly(_ on: Bool) {
        guard on != audioOnly else { return }
        audioOnly = on
        if on {
            applyAudioOnlyIfNeeded()
        } else {
            let valid = ((player.videoTrackIndexes as? [NSNumber]) ?? []).map { $0.int32Value }.filter { $0 >= 0 }
            var target: Int32?
            if let t = audioOnlySavedTrack, valid.contains(t) { target = t } else { target = valid.first }
            audioOnlySavedTrack = nil
            savedVideoTrack = nil
            if let t = target, player.currentVideoTrackIndex < 0 {
                player.currentVideoTrackIndex = t
                // Il nuovo vout riparte senza formato: ri-applicalo.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self, !self.audioOnly else { return }
                    self.applyVideoFit(self.fit)
                }
            }
        }
    }

    /// Spegne la traccia video se il "Solo audio" è attivo (anche dopo zapping/riconnessione).
    func applyAudioOnlyIfNeeded() {
        guard audioOnly, player.media != nil else { return }
        let t = player.currentVideoTrackIndex
        guard t >= 0 else { return }
        if audioOnlySavedTrack == nil { audioOnlySavedTrack = t }
        player.currentVideoTrackIndex = -1
    }

    /// Carica un file di sottotitoli scaricato e lo seleziona.
    func addExternalSubtitle(_ file: URL) {
        if let src = sourceURL { externalSubtitle = (file, src) }
        _ = player.addPlaybackSlave(file, type: .subtitle, enforce: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.refreshTracks() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.refreshTracks() }
    }

    /// Ci sono tracce di sottotitoli vere (esclusa la voce "Disattiva", indice -1)?
    var hasSubtitleTracks: Bool {
        let idx = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        return idx.contains { $0.int32Value >= 0 }
    }
}
// <<< onda5-player

/// Contenitore UIKit: ospita la superficie (persistente) del lettore a tutta dimensione.
final class VLCHostView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0.frame = bounds }
    }
}

/// Vista SwiftUI in cui compare il video del lettore.
struct VLCVideoSurface: UIViewRepresentable {
    let controller: VLCController
    func makeUIView(context: Context) -> UIView {
        let v = VLCHostView()
        v.backgroundColor = .black
        controller.attach(v)
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

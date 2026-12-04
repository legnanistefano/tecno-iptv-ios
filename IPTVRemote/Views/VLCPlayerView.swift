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

/// Lettore basato su libVLC (MobileVLCKit): riproduce QUALSIASI formato/codec IPTV
/// — MPEG-TS, HLS, HEVC, MKV, AVI — come faceva l'app Android.
/// Gestisce: riconnessione automatica, opzioni diverse per diretta/VOD,
/// tracce audio e sottotitoli, formato video, cambio canale istantaneo.
final class VLCController: NSObject, ObservableObject {

    let player = VLCMediaPlayer()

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

    /// (secondi trascorsi, durata) per salvare la ripresa visione (solo on-demand).
    var onTick: ((Double, Double) -> Void)?

    private var startMs: Int32 = 0
    private var didResume = false
    private(set) var sourceURL: URL?
    private var isLive = false
    private var userStopped = false       // true quando l'utente chiude il player
    private var isRestarting = false      // ignora il .stopped generato da noi
    private var retryCount = 0
    private let maxRetries = 6
    private var lastSeconds: Double = 0
    private var retryWork: DispatchWorkItem?
    private var retryScheduled = false    // un tentativo è già in coda: Error+Stopped contano una volta sola
    private weak var videoView: UIView?

    override init() {
        super.init()
        player.delegate = self
    }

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
        didResume = false
        userStopped = false
        retryCount = 0
        retryScheduled = false
        failed = false
        reconnecting = false
        buffering = true
        player.media = makeMedia(url: url, live: live)
    }

    /// Cambio canale (zapping): riusa lo stesso player, niente schermo nero lungo.
    func switchTo(url: URL, live: Bool) {
        retryWork?.cancel(); retryWork = nil
        isRestarting = true          // il .stopped qui sotto non è una caduta
        player.stop()
        audioTracks = []; subtitleTracks = []
        position = 0; elapsed = "0:00"; remaining = ""
        configure(url: url, startSeconds: 0, live: live)
        player.play()
    }

    /// "Riprova" manuale dopo un errore (o ritorno dalla modalità AirPlay).
    func retryNow(at seconds: Double? = nil) {
        guard let url = sourceURL else { return }
        let resume = isLive ? 0 : (seconds ?? lastSeconds)
        retryWork?.cancel(); retryWork = nil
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
        } else {
            m.addOption(":network-caching=5000")  // VOD: buffer ampio, seek fluido
            m.addOption(":file-caching=5000")
            m.addOption(":http-reconnect")
        }
        return m
    }

    func attach(_ view: UIView) {
        player.drawable = view
        videoView = view
    }
    func play() { player.play() }
    func toggle() { player.isPlaying ? player.pause() : player.play() }

    /// Stop "pulito" voluto dall'utente: niente riconnessioni dopo.
    func stop() {
        userStopped = true
        retryWork?.cancel(); retryWork = nil
        retryScheduled = false
        reconnecting = false
        player.stop()
    }

    func seek(fraction f: Double) {
        player.position = Float(min(max(f, 0), 1))
    }
    func skip(_ seconds: Int32) {
        let cur = player.time.intValue
        player.time = VLCTime(int: max(0, cur + seconds * 1000))
    }
    var currentSeconds: Double { Double(player.time.intValue) / 1000.0 }
    /// Durata totale (0 se sconosciuta, es. diretta).
    var durationSeconds: Double {
        guard let ms = player.media?.length.intValue, ms > 0 else { return 0 }
        return Double(ms) / 1000.0
    }

    // MARK: - riconnessione automatica (backoff 1,2,4,8,15,15 s)

    private func handlePossibleDrop() {
        guard !userStopped, !retryScheduled, let url = sourceURL else { return }
        guard retryCount < maxRetries else {
            reconnecting = false
            buffering = false
            failed = true
            return
        }
        retryCount += 1
        reconnecting = true
        buffering = true
        failed = false
        let delay = min(pow(2.0, Double(retryCount - 1)), 15.0)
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
            self.player.media = self.makeMedia(url: url, live: self.isLive)
            self.player.play()
        }
        retryWork?.cancel()
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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
}

extension VLCController: VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification!) {
        // Lo stato va letto ADESSO: VLC manda gli eventi a raffica (Playing+Buffering,
        // Error+Stopped) e nel blocco differito si vedrebbe solo l'ultimo.
        let state = player.state
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.playing = self.player.isPlaying
            switch state {
            case .opening, .buffering:
                self.isRestarting = false
                if !self.player.isPlaying { self.buffering = true }
            case .error:
                self.buffering = false
                if !self.userStopped { self.handlePossibleDrop() }
            case .stopped, .ended:
                if self.isRestarting { self.isRestarting = false; break }
                if self.userStopped { break }
                // Diretta caduta -> riaggancia. VOD: è la fine vera solo se siamo
                // negli ultimi 30 s; prima è una connessione interrotta -> riprende da lì.
                let dur = self.durationSeconds
                let vodCut = !self.isLive && (self.reconnecting || (dur > 0 && self.lastSeconds < dur - 30))
                if self.isLive || vodCut { self.handlePossibleDrop() }
            case .playing:
                self.buffering = false
                self.failed = false
                // Diretta: ripartita = tutto ok. Film: azzera i tentativi solo quando
                // riprende davvero ad avanzare (vedi mediaPlayerTimeChanged), altrimenti un
                // file che finisce prima della durata dichiarata si riaprirebbe all'infinito.
                if self.isLive { self.retryCount = 0 }
                self.reconnecting = false
                self.seekable = self.player.isSeekable
                if !self.didResume, self.startMs > 3000 {
                    self.player.time = VLCTime(int: self.startMs)
                }
                self.didResume = true
                // Prima del vout VLC ignora aspect/crop: ri-applica qui.
                self.applyVideoFit(self.fit)
                self.refreshTracks()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.refreshTracks()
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
            if !self.isLive, self.retryCount > 0, self.currentSeconds > Double(self.startMs) / 1000 + 30 {
                self.retryCount = 0
            }
            self.onTick?(self.currentSeconds, self.durationSeconds)
        }
    }
}

/// Superficie UIKit su cui VLC disegna il video.
struct VLCVideoSurface: UIViewRepresentable {
    let controller: VLCController
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        controller.attach(v)
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

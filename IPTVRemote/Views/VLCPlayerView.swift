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

    // Velocità e sincronia: tornano ai valori normali a ogni nuovo contenuto.
    @Published private(set) var rate: Float = 1
    @Published private(set) var audioDelayMs = 0
    @Published private(set) var subtitleDelayMs = 0
    @Published private(set) var subtitleSize: SubtitleSize = VLCController.savedSubtitleSize

    /// Registrazione della diretta in corso.
    @Published private(set) var recording = false

    /// (secondi trascorsi, durata) per salvare la ripresa visione (solo on-demand).
    var onTick: ((Double, Double) -> Void)?
    /// Fine VERA di un contenuto on-demand (non le interruzioni che fanno riconnettere).
    var onEnded: (() -> Void)?
    /// Registrazione chiusa da VLC senza richiesta dell'utente (flusso caduto, cambio
    /// contenuto…): riceve il percorso del file prodotto, se noto.
    var onRecordingStopped: ((String?) -> Void)?
    /// Chiave di ripresa del contenuto attuale (cambia passando all'episodio successivo).
    var resumeKey: String?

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
    private var endedFired = false        // la fine del contenuto è già stata segnalata
    private var recordingCompletion: ((String?) -> Void)?
    private var inBackground = false
    private var savedVideoTrack: Int32?   // traccia video spenta mentre l'app è in background

    private static var savedSubtitleSize: SubtitleSize {
        SubtitleSize(rawValue: UserDefaults.standard.integer(forKey: "subtitleScale")) ?? .normal
    }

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
        lastSeconds = live ? 0 : max(0, startSeconds)
        didResume = false
        userStopped = false
        retryCount = 0
        retryScheduled = false
        failed = false
        reconnecting = false
        buffering = true
        endedFired = false
        savedVideoTrack = nil
        player.media = makeMedia(url: url, live: live)
    }

    /// Cambio canale (zapping) o episodio: riusa lo stesso player, niente schermo nero lungo.
    /// Velocità e ritardi tornano ai valori normali (nuovo contenuto).
    func switchTo(url: URL, live: Bool, startSeconds: Double = 0) {
        retryWork?.cancel(); retryWork = nil
        if recording { interruptRecording() }
        isRestarting = true          // il .stopped qui sotto non è una caduta
        player.stop()
        audioTracks = []; subtitleTracks = []
        position = 0; elapsed = "0:00"; remaining = ""
        lastSeconds = 0
        resetTuning()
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
        } else {
            m.addOption(":network-caching=5000")  // VOD: buffer ampio, seek fluido
            m.addOption(":file-caching=5000")
            m.addOption(":http-reconnect")
        }
        if subtitleSize != .normal {
            m.addOption(":sub-text-scale=\(subtitleSize.rawValue)")
        }
        return m
    }

    func attach(_ view: UIView) {
        player.drawable = view
        videoView = view
    }
    func play() { player.play() }
    func pause() { player.pause() }
    func toggle() { player.isPlaying ? player.pause() : player.play() }

    /// Stop "pulito" voluto dall'utente: niente riconnessioni dopo.
    func stop() {
        userStopped = true
        retryWork?.cancel(); retryWork = nil
        retryScheduled = false
        reconnecting = false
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

    // MARK: - riconnessione automatica (backoff 1,2,4,8,15,15 s)

    private func handlePossibleDrop() {
        // Il flusso è caduto: la registrazione in corso si chiude qui (file salvato).
        if recording { interruptRecording() }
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
            self.savedVideoTrack = nil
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
                // Diretta: ripartita = tutto ok. Film: azzera i tentativi solo quando
                // riprende davvero ad avanzare (vedi mediaPlayerTimeChanged), altrimenti un
                // file che finisce prima della durata dichiarata si riaprirebbe all'infinito.
                if self.isLive { self.retryCount = 0 }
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.refreshTracks()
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
            if !self.isLive, self.retryCount > 0, self.currentSeconds > Double(self.startMs) / 1000 + 30 {
                self.retryCount = 0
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

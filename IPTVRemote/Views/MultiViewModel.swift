import SwiftUI
import Combine
import MobileVLCKit
import XtreamKit

// MARK: - Multischermo: modello (riquadri, audio, avvio dei lettori)

/// Disposizione del multischermo: 2 canali affiancati o 4 in griglia 2×2.
enum MultiViewLayout: Int, CaseIterable, Identifiable {
    case duo = 2, quad = 4

    var id: Int { rawValue }
    var label: String { self == .duo ? "2 canali" : "4 canali" }
    var icon: String { self == .duo ? "rectangle.split.2x1" : "rectangle.split.2x2" }

    /// Risoluzione massima scelta dai flussi adattivi (HLS/DASH): i riquadri
    /// sono piccoli, inutile scaricare e decodificare il Full HD.
    var maxVideoWidth: Int { self == .duo ? 1280 : 1024 }
    var maxVideoHeight: Int { self == .duo ? 720 : 576 }
}

/// Un riquadro del multischermo: canale mostrato + il suo lettore VLC.
/// Cambiando canale (o con "Riprova") il lettore viene sostituito da uno nuovo:
/// così le opzioni "leggere" del multischermo valgono anche per il nuovo flusso.
@MainActor
final class MultiViewTile: ObservableObject, Identifiable {
    let id = UUID()
    @Published fileprivate(set) var channel: XtreamLiveStream
    @Published fileprivate(set) var vlc = VLCController()
    /// Indirizzo del canale non disponibile (account scollegato).
    @Published fileprivate(set) var noURL = false

    /// Traccia audio spenta quando il riquadro ha perso la selezione: si riaccende quella.
    fileprivate var audioTrack: Int32?
    fileprivate var playingSub: AnyCancellable?
    fileprivate var startTask: Task<Void, Never>?
    fileprivate var audioTask: Task<Void, Never>?

    init(channel: XtreamLiveStream) {
        self.channel = channel
    }
}

@MainActor
final class MultiViewModel: ObservableObject {
    @Published private(set) var tiles: [MultiViewTile] = []
    @Published private(set) var selectedID: UUID?
    @Published private(set) var layout: MultiViewLayout = .quad

    /// true mentre i lettori devono girare (dopo il controllo VPN, non durante lo schermo intero).
    private(set) var running = false
    /// App in background: i riquadri senza audio sono fermi, il selezionato va solo in audio.
    private var backgrounded = false
    private weak var app: AppState?
    /// Canali da usare, in ordine, per riempire i riquadri nuovi.
    private var candidates: [XtreamLiveStream] = []
    /// Lettore del riquadro passato allo schermo intero (stesso flusso, nessuna riapertura).
    private(set) var lentPlayer: VLCController?
    private var lentTileID: UUID?

    var selectedTile: MultiViewTile? { tiles.first { $0.id == selectedID } }

    /// "Un riquadro alla volta" (scelta dell'utente, spenta di base): è dal vivo solo il
    /// riquadro selezionato, toccandone un altro il flusso passa a quello. Serve con gli
    /// abbonamenti che tengono una sola connessione per volta (gli altri riquadri
    /// resterebbero su "Riconnessione…"). Di base tutti i riquadri sono dal vivo, come prima.
    var singleConnection: Bool { UserDefaults.standard.bool(forKey: Self.oneAtATimeKey) }
    static let oneAtATimeKey = "multiViewOneAtATime"

    /// Attiva/disattiva "Un riquadro alla volta" mentre il multischermo è aperto.
    func setOneAtATime(_ on: Bool) {
        guard on != singleConnection else { return }
        objectWillChange.send()
        UserDefaults.standard.set(on, forKey: Self.oneAtATimeKey)
        guard running, !backgrounded else { return }
        if on {
            for t in tiles where t.id != selectedID { stopTile(t) }
            if let t = selectedTile, !t.vlc.isRunning { start(t, delaySteps: 0) }
        } else {
            for (i, t) in tiles.filter({ !$0.vlc.isRunning }).enumerated() { start(t, delaySteps: i) }
        }
    }

    /// Indirizzo del primo riquadro (per il controllo VPN prima di partire).
    var firstURL: URL? {
        guard let t = tiles.first else { return nil }
        return streamURL(for: t.channel)
    }

    // MARK: preparazione

    func setup(app: AppState, layout: MultiViewLayout, candidates: [XtreamLiveStream]) {
        self.app = app
        self.layout = layout
        self.candidates = candidates
        tiles = candidates.prefix(layout.rawValue).map { MultiViewTile(channel: $0) }
        selectedID = tiles.first?.id
    }

    private func streamURL(for ch: XtreamLiveStream) -> URL? {
        app?.client?.playbackURL(live: ch)
    }

    // MARK: avvio / arresto

    /// Avvia tutti i riquadri, scaglionati (quattro flussi aperti nello stesso istante
    /// appesantiscono rete e decodifica proprio all'avvio).
    func startAll() {
        running = true
        backgrounded = false
        DownloadManager.shared.beginPlayback("multiview")   // con una connessione i download aspettano
        VLCController.activateAudioSession()
        // Il riquadro con l'audio parte per primo.
        var ordered = tiles
        if let i = ordered.firstIndex(where: { $0.id == selectedID }) {
            ordered.insert(ordered.remove(at: i), at: 0)
        }
        if singleConnection {
            if let t = ordered.first, !t.vlc.isRunning { start(t, delaySteps: 0) }
            return
        }
        // Un riquadro col lettore ancora acceso (ripreso dallo schermo intero) non si riapre.
        for (i, t) in ordered.filter({ !$0.vlc.isRunning }).enumerated() { start(t, delaySteps: i) }
    }

    /// Ferma tutti i lettori (chiusura, schermo intero su un canale).
    func stopAll() {
        running = false
        backgrounded = false
        for t in tiles { stopTile(t) }
        DownloadManager.shared.endPlayback("multiview")
    }

    /// "Riprova" su un riquadro in errore.
    func retry(_ t: MultiViewTile) {
        guard running, !backgrounded else { return }
        if singleConnection && t.id != selectedID { select(t); return }
        start(t, delaySteps: 0)
    }

    private func start(_ t: MultiViewTile, delaySteps: Int) {
        t.startTask?.cancel(); t.startTask = nil
        t.audioTask?.cancel(); t.audioTask = nil
        t.playingSub = nil
        t.audioTrack = nil

        // Un lettore mai avviato si riusa; altrimenti se ne crea uno nuovo
        // (la superficie video viene ricreata e agganciata al nuovo lettore).
        let ctl: VLCController
        if t.vlc.sourceURL == nil {
            ctl = t.vlc
        } else {
            t.vlc.stop()
            ctl = VLCController()
            t.vlc = ctl
        }
        guard let url = streamURL(for: t.channel) else {
            t.noURL = true
            return
        }
        t.noURL = false

        observePlaying(t, ctl)

        let layout = self.layout
        t.startTask = Task { @MainActor [weak self, weak t] in
            if delaySteps > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delaySteps) * 250_000_000)
            }
            // Aspetta che la superficie video sia agganciata (al massimo ~1 s).
            var waited = 0
            while ctl.player.drawable == nil && waited < 20 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                waited += 1
            }
            guard !Task.isCancelled, let self, let t, t.vlc === ctl, self.running else { return }
            t.startTask = nil
            ctl.startMultiView(url: url, layout: layout)
            // Muto subito: l'audio dei riquadri non selezionati non deve mai sentirsi.
            ctl.setMultiViewMuted(t.id != self.selectedID)
        }
    }

    /// A ogni (ri)partenza del flusso: formato "Adatta" e audio solo se selezionato.
    private func observePlaying(_ t: MultiViewTile, _ ctl: VLCController) {
        t.playingSub = ctl.$playing
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self, weak t, weak ctl] _ in
                // Dopo il blocco di VLCController che ha pubblicato `playing`
                // (che applica il formato video salvato per il player normale).
                Task { @MainActor in
                    guard let self, let t, let ctl, t.vlc === ctl else { return }
                    self.didStartPlaying(t)
                }
            }
    }

    // MARK: schermo intero: il lettore del riquadro passa al player e poi torna

    /// Consegna il lettore del riquadro allo schermo intero, che continua lo STESSO flusso
    /// senza chiuderlo e riaprirlo (molti server rifiutano per un po' lo stesso canale
    /// appena chiuso: restava su "Riconnessione…"). nil = riquadro non in riproduzione
    /// sana: si usa l'apertura normale. Il riquadro resta con un lettore vuoto.
    func lendPlayer(from t: MultiViewTile) -> VLCController? {
        let ctl = t.vlc
        guard ctl.canHandOver(url: streamURL(for: t.channel)) else { return nil }
        t.startTask?.cancel(); t.startTask = nil
        t.audioTask?.cancel(); t.audioTask = nil
        t.playingSub = nil
        t.audioTrack = nil
        t.vlc = VLCController()
        lentPlayer = ctl
        lentTileID = t.id
        return ctl
    }

    /// Chiusura dello schermo intero: true = non fermare il lettore, lo riprende il multischermo.
    func acceptsReturn(of c: VLCController) -> Bool {
        c === lentPlayer || tiles.contains { $0.vlc === c }
    }

    /// Ritorno dallo schermo intero (prima di startAll): il riquadro riprende il lettore
    /// se mostra ancora quel canale e la diretta è sana; altrimenti lo si ferma.
    func takeBackLentPlayer() {
        guard let ctl = lentPlayer else { return }
        let id = lentTileID
        lentPlayer = nil
        lentTileID = nil
        guard let id, let t = tiles.first(where: { $0.id == id }),
              ctl.canHandOver(url: streamURL(for: t.channel)) else {
            ctl.stop()
            return
        }
        t.vlc.stop()                 // lettore vuoto messo durante lo schermo intero
        t.vlc = ctl                  // nuova VLCVideoSurface: la superficie torna nel riquadro
        t.noURL = false
        observePlaying(t, ctl)
        didStartPlaying(t)           // "Adatta" e audio solo se selezionato
    }

    /// Chiusura del multischermo: ferma anche il lettore prestato.
    func releaseLentPlayer() {
        lentPlayer?.stop()
        lentPlayer = nil
        lentTileID = nil
    }

    private func stopTile(_ t: MultiViewTile) {
        t.startTask?.cancel(); t.startTask = nil
        t.audioTask?.cancel(); t.audioTask = nil
        t.playingSub = nil
        t.vlc.stop()
    }

    private func didStartPlaying(_ t: MultiViewTile) {
        let ctl = t.vlc
        ctl.applyMultiViewFit()
        applyAudio(t)
        // Le tracce audio arrivano dopo .playing: ricontrolla poco dopo.
        t.audioTask?.cancel()
        t.audioTask = Task { @MainActor [weak self, weak t] in
            for delay in [1_500_000_000, 4_000_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self, let t, t.vlc === ctl else { return }
                self.applyAudio(t)
            }
        }
    }

    // MARK: audio: solo il riquadro selezionato

    func select(_ t: MultiViewTile) {
        guard selectedID != t.id else { return }
        let old = selectedTile
        selectedID = t.id
        if singleConnection && running && !backgrounded {
            // Una sola connessione: si chiude il riquadro di prima e parte questo.
            if let old { stopTile(old) }
            if !t.vlc.isRunning { start(t, delaySteps: 0) }
        }
        for tile in tiles { applyAudio(tile) }
    }

    /// Selezionato: audio acceso. Gli altri: muti e con la traccia audio spenta
    /// (VLC smette anche di decodificarla: meno lavoro per la CPU).
    private func applyAudio(_ t: MultiViewTile) {
        let ctl = t.vlc
        let on = t.id == selectedID
        ctl.setMultiViewMuted(!on)
        guard ctl.player.media != nil, ctl.player.isPlaying else { return }
        let current = ctl.player.currentAudioTrackIndex
        if on {
            if current < 0, let idx = t.audioTrack ?? ctl.firstAudioTrackIndex {
                ctl.setAudioTrack(idx)
            }
        } else if current >= 0 {
            t.audioTrack = current
            ctl.setAudioTrack(-1)
        }
    }

    // MARK: canali e disposizione

    /// Mette `ch` nel riquadro `t`. Se il canale è già in un altro riquadro,
    /// i due si scambiano (niente doppio flusso dello stesso canale).
    func setChannel(_ ch: XtreamLiveStream, for t: MultiViewTile) {
        guard t.channel.streamId != ch.streamId else { return }
        if let other = tiles.first(where: { $0 !== t && $0.channel.streamId == ch.streamId }) {
            other.channel = t.channel
            if running && !backgrounded && (!singleConnection || other.id == selectedID) { start(other, delaySteps: 1) }
        }
        t.channel = ch
        if running && !backgrounded && (!singleConnection || t.id == selectedID) { start(t, delaySteps: 0) }
    }

    /// Cambia la disposizione: da 2 a 4 aggiunge i canali successivi della lista,
    /// da 4 a 2 chiude gli ultimi due riquadri.
    func setLayout(_ l: MultiViewLayout) {
        guard l != layout else { return }
        layout = l
        if tiles.count > l.rawValue {
            let removed = tiles[l.rawValue...]
            for t in removed { stopTile(t) }
            tiles.removeLast(tiles.count - l.rawValue)
            if selectedTile == nil, let first = tiles.first {
                selectedID = first.id
                applyAudio(first)
            }
        } else {
            let shown = Set(tiles.map { $0.channel.streamId })
            let missing = l.rawValue - tiles.count
            let extra = candidates.filter { !shown.contains($0.streamId) }.prefix(missing)
            let added = extra.map { MultiViewTile(channel: $0) }
            tiles.append(contentsOf: added)
            if selectedID == nil { selectedID = tiles.first?.id }
            if running && !backgrounded && !singleConnection {
                for (i, t) in added.enumerated() { start(t, delaySteps: i) }
            }
        }
    }

    // MARK: background (schermo bloccato)

    /// In background resta solo l'audio del riquadro selezionato: gli altri si fermano.
    func enterBackground() {
        guard running, !backgrounded else { return }
        backgrounded = true
        for t in tiles {
            if t.id == selectedID { t.vlc.enterBackground() } else { stopTile(t) }
        }
    }

    func enterForeground() {
        guard running, backgrounded else { return }
        backgrounded = false
        var step = 0
        for t in tiles {
            if t.id == selectedID {
                t.vlc.enterForeground()
            } else if !singleConnection {
                start(t, delaySteps: step)
                step += 1
            }
        }
    }
}

// MARK: - Aggiunte al lettore VLC per il multischermo

extension VLCController {
    /// Avvia una diretta con opzioni leggere: buffer più corto, risoluzione massima
    /// limitata sui flussi adattivi, filtro di deblocking saltato nella decodifica
    /// software, niente sottotitoli/televideo.
    func startMultiView(url: URL, layout: MultiViewLayout) {
        configure(url: url, startSeconds: 0, live: true)
        if let m = player.media {
            // Le opzioni aggiunte dopo quelle standard le sostituiscono.
            m.addOption(":network-caching=2000")
            m.addOption(":live-caching=2000")
            m.addOption(":adaptive-maxwidth=\(layout.maxVideoWidth)")
            m.addOption(":adaptive-maxheight=\(layout.maxVideoHeight)")
            m.addOption(":avcodec-skiploopfilter=\(layout == .quad ? 4 : 1)")
            m.addOption(":avcodec-fast")
            m.addOption(":no-spu")
        }
        play()
    }

    /// Muto / audio acceso (VLCAudio del lettore).
    func setMultiViewMuted(_ muted: Bool) {
        // Sempre impostato: senza uscita audio VLC ignora il comando (e la lettura non è
        // affidabile), per questo viene ripetuto quando il flusso parte.
        if let a = player.audio as VLCAudio? { a.isMuted = muted }
    }

    /// Prima traccia audio vera (VLC mette in testa "Disattiva" con indice -1).
    var firstAudioTrackIndex: Int32? {
        let idx = (player.audioTrackIndexes as? [NSNumber]) ?? []
        return idx.map { $0.int32Value }.first { $0 >= 0 }
    }

    /// Nei riquadri il video è sempre "Adatta", senza toccare il formato salvato
    /// per il player a schermo intero.
    func applyMultiViewFit() {
        player.scaleFactor = 0
        "".withCString { player.videoAspectRatio = UnsafeMutablePointer(mutating: $0) }
        "".withCString { player.videoCropGeometry = UnsafeMutablePointer(mutating: $0) }
    }
}

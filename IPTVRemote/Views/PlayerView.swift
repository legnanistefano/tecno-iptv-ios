import SwiftUI
import Combine
import AVFoundation
import MediaPlayer
import XtreamKit

/// Apertura del player in diretta: lista su cui fare zapping + canale di partenza.
struct LiveLaunch: Identifiable {
    let id = UUID()
    let url: URL
    let channels: [XtreamLiveStream]
    let index: Int
    /// Lettore già avviato da riusare (multischermo → schermo intero).
    var player: VLCController? = nil
}

/// Episodio in coda (serie): il player passa da solo al successivo a fine puntata.
struct EpisodeQueueItem: Identifiable {
    let id: String           // id dell'episodio
    let title: String        // es. "S1 E3 · Titolo"
    let url: URL             // file scaricato se presente, altrimenti flusso in streaming
    let resumeKey: String    // "ep:<id episodio>"
    let onStart: () -> Void  // lo registra in "Continua a guardare" (app.noteWatching …)
}

/// Player a schermo intero basato su VLC (vedi VLCPlayerView.swift).
///
/// - Diretta: cambio canale con ◀︎ ▶︎, scorrendo a destra/sinistra o dalla lista
///   laterale, ritorno al canale precedente; riconnessione automatica se il flusso
///   cade; registrazione in Documents/Recordings.
/// - On-demand (`resumeKey`): barra di avanzamento, ±10 s con doppio tocco ai lati,
///   salvataggio e ripresa della posizione; con `episodes` passa all'episodio
///   successivo (conto alla rovescia di 10 s a fine puntata).
/// - Diretta in pausa (differita): riprende dallo stesso punto, bollino "IN DIFFERITA",
///   "Torna alla diretta"; sui canali con archivio anche −5/−15 min (catchup).
/// - Sempre: tracce audio/sottotitoli, formato video (Adatta/Riempi/16:9/4:3/1:1),
///   velocità e sincronia, info flusso, luminosità (scorri a sinistra) e volume
///   (scorri a destra), rotazione, comandi sulla schermata di blocco, controllo VPN,
///   Picture in Picture (lettore di sistema) e timer di spegnimento.
struct PlayerView: View {
    let url: URL
    let title: String
    let live: Bool
    var resumeKey: String? = nil
    var channels: [XtreamLiveStream] = []
    var channelIndex: Int = 0
    var episodes: [EpisodeQueueItem] = []
    var episodeIndex: Int = 0

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Aperto da una piattaforma: comandi con il suo aspetto e schermo in orizzontale.
    @Environment(\.playerSkin) private var skin
    @State private var skinHold = false
    /// Chiesto dai comandi di una piattaforma: in verticale il video sta in alto, sotto l'orologio.
    @State private var skinVideoTop = false
    @StateObject private var vlc: VLCController
    /// Lettore già avviato (multischermo → schermo intero): niente riapertura dello stesso flusso.
    private let adoptedPlayer: VLCController?
    /// Alla chiusura: true = il lettore resta acceso (lo riprende il multischermo).
    private let onHandBack: ((VLCController) -> Bool)?
    /// Chiusura definitiva chiesta dall'utente (timer di spegnimento, Stop dal Watch):
    /// chi ha aperto il player (multischermo) non deve far ripartire i suoi riquadri.
    private let onFinalClose: (() -> Void)?

    init(url: URL, title: String, live: Bool, resumeKey: String? = nil,
         channels: [XtreamLiveStream] = [], channelIndex: Int = 0,
         episodes: [EpisodeQueueItem] = [], episodeIndex: Int = 0,
         adoptedPlayer: VLCController? = nil,
         onHandBack: ((VLCController) -> Bool)? = nil,
         onFinalClose: (() -> Void)? = nil) {
        self.url = url
        self.title = title
        self.live = live
        self.resumeKey = resumeKey
        self.channels = channels
        self.channelIndex = channelIndex
        self.episodes = episodes
        self.episodeIndex = episodeIndex
        self.adoptedPlayer = adoptedPlayer
        self.onHandBack = onHandBack
        self.onFinalClose = onFinalClose
        // >>> onda5-mini
        // Stesso canale che suona nel mini-lettore: il player ne prende il lettore (niente riapertura).
        let fromMini = adoptedPlayer == nil ? MiniPlayerCenter.shared.claim(url: url, live: live) : nil
        _vlc = StateObject(wrappedValue: adoptedPlayer ?? fromMini ?? VLCController(normalizeAudio: VLCController.audioNormalizeEnabled))
        // <<< onda5-mini
    }

    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    @State private var index = 0
    @State private var currentTitle = ""
    @State private var zapTask: Task<Void, Never>?
    @State private var showTracks = false
    @State private var showChannelList = false
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    @State private var dragAxis: DragAxis?
    @State private var dragStartValue: Float = 0
    @State private var hud: HUD?
    @State private var hudTask: Task<Void, Never>?
    @State private var seekFlash = 0            // -1 indietro, +1 avanti
    @State private var landscape = false
    @State private var airPlay: AirPlayLaunch?
    @State private var started = false
    @State private var didBegin = false            // riproduzione avviata (dopo l'eventuale controllo VPN)
    @State private var vpnGate = false
    @State private var vpnGateNext = false         // il controllo VPN in corso riguarda l'episodio successivo
    @State private var vpnWarned = false           // l'avviso VPN è già stato mostrato (modalità "Avvisa": non ripeterlo a ogni puntata)
    @State private var tickTask: Task<Void, Never>?

    // Episodi
    @State private var currentResumeKey: String?
    @State private var epIndex = 0
    /// Puntata scelta dall'elenco (nil = la successiva).
    @State private var epTarget: Int?
    @State private var nextCountdown: Int?
    @State private var nextTask: Task<Void, Never>?
    @State private var currentEnded = false         // il contenuto attuale è arrivato alla fine

    // Diretta: canale in onda (dopo l'attesa dello zapping) e quello di prima.
    @State private var playingIndex: Int?
    @State private var previousIndex: Int?

    // Registrazione
    @State private var recStart: Date?
    @State private var recChannel = ""
    @State private var recSession: URL?

    // Velocità e sincronia / info flusso
    @State private var showTuning = false
    @State private var showInfo = false
    @State private var info: StreamInfo?

    // Picture in Picture (lettore di sistema)
    @State private var pipLaunch: AirPlayLaunch?

    // Differita dall'archivio (catchup): istante reale da cui parte il file d'archivio.
    @State private var archiveStart: Date?
    /// Momento della richiesta dell'archivio: il file arriva solo fin lì (fine del pezzo).
    @State private var archiveEnd: Date?
    @State private var archiveTask: Task<Void, Never>?

    // Timer di spegnimento
    @State private var sleepTimer: SleepTimer?
    @State private var sleepChoice: Int?            // minuti scelti, -1 = fine programma
    @State private var sleepFading = false

    // Chromecast (pannello CastPickerSheet)
    @State private var chromecast: ChromecastLaunch?
    @State private var castTookOver = false   // la TV ha preso il posto di VLC (resta vero anche chiudendo il pannello)

    // >>> onda5-mini
    /// "Riduci": alla chiusura il lettore passa al mini-lettore invece di fermarsi.
    @State private var miniHandOff: MiniPlayerSession?
    /// Il lettore viene dal mini-lettore: continua lo stesso flusso.
    @State private var continuingFromMini = false
    // <<< onda5-mini
    // >>> onda5-player
    @State private var showKeypad = false
    @StateObject private var autoSubs = AutoSubtitleLoader()
    // <<< onda5-player
    /// Chiave di questo player in ScreenWake (blocco automatico dello schermo).
    @State private var screenWakeKey = "player-" + UUID().uuidString
    /// Player chiuso (teardown fatto): il lettore può continuare nel mini o nel multischermo,
    /// ma questa vista non deve più tenere acceso lo schermo.
    @State private var screenWakeReleased = false

    private struct AirPlayLaunch: Equatable { let url: URL; let start: Double }

    private enum SleepTimer: Equatable {
        case at(Date)               // 15 / 30 / 60 / 90 minuti
        case programEnd(Date)       // diretta: fine del programma (orario di messa in onda)
        case contentEnd(Date)       // on demand: fine del film/episodio (stima aggiornata ogni secondo)
    }

    private enum DragAxis { case horizontal, brightness, volume }
    private struct HUD: Equatable { let icon: String; let value: Float }

    private var canZap: Bool { live && channels.count > 1 }
    private var hasNextEpisode: Bool { !live && epIndex + 1 < episodes.count }
    private var canGoBack: Bool {
        guard canZap, let p = previousIndex else { return false }
        return p < channels.count
    }
    /// AirPlay o Picture in Picture aperti (VLC fermo).
    private var inSystemPlayer: Bool { airPlay != nil || pipLaunch != nil }
    /// Schermo sempre acceso solo mentre VLC va qui sull'iPhone (o sta aprendo/riconnettendo
    /// il flusso). In pausa (anche la pausa della diretta), a lettore fermo o in errore, e con
    /// il video passato ad AirPlay/PiP (lo gestisce il lettore di sistema) o al Chromecast,
    /// iOS può bloccare lo schermo come al solito.
    private var keepsScreenOn: Bool {
        guard didBegin, !screenWakeReleased, !vpnGate, !inSystemPlayer, !castTookOver else { return false }
        if vlc.playing { return true }
        let loading = vlc.buffering || vlc.reconnecting
        return loading && !vlc.livePaused && !vlc.failed && vlc.player.state != .paused
    }
    /// Il canale attuale ha l'archivio (catchup Xtream).
    private var canCatchup: Bool {
        guard live, !app.isM3U, app.client != nil, index < channels.count else { return false }
        return channels[index].tvArchive
    }
    /// Si sta guardando la diretta in ritardo (pausa, differita o archivio).
    private var isTimeshifted: Bool {
        live && (archiveStart != nil || vlc.livePaused || vlc.behindLive > 0)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                VLCVideoSurface(controller: vlc)
                    .frame(maxWidth: .infinity, maxHeight: videoOnTop(geo) ? geo.size.width * 9 / 16 : .infinity)
                    .padding(.top, videoOnTop(geo) ? max(geo.safeAreaInsets.top, 12) : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea()
                // >>> onda5-player
                if vlc.audioOnly && !inSystemPlayer {
                    AudioOnlyBackdrop(title: currentTitle, subtitle: nowOnAir?.title)
                }
                // <<< onda5-player
                // Necessaria per regolare il volume di sistema col gesto (e nasconde l'HUD di iOS).
                SystemVolumeView().frame(width: 1, height: 1).opacity(0.01)

                gestureLayer(geo)
                statusOverlay

                topLeadingOverlay
                if let start = recStart { recBadge(start) }

                if showControls || pageStays(geo) {
                    if let skin {
                        skin.platform.app.controls(skinContext(skin, geo)).transition(.opacity)
                    } else {
                        controls(geo).transition(.opacity)
                    }
                }
                // Sopra i comandi: in verticale la pagina di una piattaforma li coprirebbe. Non prendono tocchi.
                if let hud { hudView(hud) }
                if seekFlash != 0 { seekFlashView(geo) }
                if let toast { toastView(toast) }
                if let n = nextCountdown, hasNextEpisode {
                    nextEpisodeCard(n, geo).transition(.opacity).zIndex(5)
                }
                if showChannelList && canZap {
                    channelPanel(geo).transition(.move(edge: .trailing))
                }
                // >>> onda5-player
                if showKeypad && canZap {
                    ChannelKeypadOverlay(isPresented: $showKeypad) { n in goToChannelNumber(n) }
                        .transition(.opacity)
                        .zIndex(6)
                }
                // <<< onda5-player
                if let a = airPlay {
                    AirPlayPlayerView(url: a.url, title: currentTitle, startSeconds: a.start) { secs in
                        returnFromSystemPlayer(secs, start: a.start)
                    }
                    .transition(.opacity)
                    .zIndex(10)
                }
                if let p = pipLaunch {
                    PiPPlayerView(url: p.url, title: currentTitle, live: live, startSeconds: p.start) { secs in
                        returnFromSystemPlayer(secs, start: p.start)
                    }
                    .transition(.opacity)
                    .zIndex(10)
                }
                if vpnGate {
                    VPNGateView(
                        blocking: VPNMonitor.shared.mode == .block,
                        onContinue: {
                            if vpnGateNext { vpnGateNext = false; vpnGate = false; playNextEpisode(skipVPN: true) }
                            else { beginPlayback() }
                        },
                        onCancel: {
                            vpnGate = false
                            // Sull'episodio successivo "Annulla" chiude solo l'avviso, non il player.
                            if vpnGateNext { vpnGateNext = false; epTarget = nil } else { dismiss() }
                        }
                    )
                    .transition(.opacity)
                    .zIndex(20)
                }
            }
            .onChange(of: geo.size) { _ in
                // Dopo una rotazione ricalcola il ritaglio di "Riempi".
                guard vlc.fit == .fill else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { vlc.applyVideoFit(.fill) }
            }
            .onChange(of: skinVideoTop) { _ in
                guard vlc.fit == .fill else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { vlc.applyVideoFit(.fill) }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.25), value: showChannelList)
        .animation(.easeInOut(duration: 0.2), value: nextCountdown == nil)
        .sheet(isPresented: $showTracks) {
            // onda5-player: "Cerca online…" (OpenSubtitles) solo per i contenuti on demand
            TrackSelectionSheet(vlc: vlc, online: live ? nil : subtitleRequest)
        }
        .sheet(isPresented: $showTuning) { PlaybackTuningSheet(vlc: vlc, live: live) }
        .sheet(item: $chromecast) { c in
            CastPickerSheet(
                url: c.url, title: currentTitle, live: live, startSeconds: c.start,
                tookOver: $castTookOver,
                onStartedCasting: {
                    // La TV scarica il flusso da sola: l'iPhone si ferma (spesso è ammessa una sola connessione).
                    cancelNextEpisode()
                    vlc.stop()
                    NowPlayingService.shared.deactivate()
                },
                onStoppedCasting: { secs in
                    // Player già chiuso (teardown stacca le chiusure di VLC): niente ripartenza.
                    guard vlc.onEnded != nil else { return }
                    // Trasmissione finita: si riprende sull'iPhone (nei film dal punto raggiunto sulla TV).
                    vlc.retryNow(at: live ? nil : secs)
                    registerRemote()
                }
            )
        }
        .onAppear { startPlayback() }
        .onDisappear { teardown() }
        // Tocco su un promemoria: chiudi questo player (aperto da qualunque scheda),
        // Live TV deve poter presentare il canale richiesto.
        .onReceive(app.$pendingLiveStreamID) { id in if id != nil { dismiss() } }
        // Link tecno://tab/… o ricerca (widget, Siri): chiudi il player, la scheda richiesta deve vedersi.
        .onReceive(app.$pendingTab) { t in if t != nil { dismiss() } }
        .onReceive(app.$pendingSearch) { q in if q != nil { dismiss() } }
        // Chromecast: se la TV si ferma a pannello chiuso, VLC riparte. @Published avvisa
        // prima di cambiare il valore: isCasting si legge al giro successivo.
        .onReceive(CastManager.shared.$playback.combineLatest(CastManager.shared.$connection)) { _ in
            DispatchQueue.main.async { resumeAfterCastIfNeeded() }
        }
        .onChange(of: vlc.playing) { _ in updateNowPlaying() }
        // Schermo acceso solo mentre si guarda (vedi keepsScreenOn).
        .onChange(of: keepsScreenOn) { on in ScreenWake.keepAwake(on, by: screenWakeKey) }
        // >>> onda5-player: sottotitoli automatici all'avvio di film/episodi
        .onChange(of: vlc.playing) { p in
            guard p, !live, didBegin, !inSystemPlayer else { return }
            autoSubs.contentStarted(subtitleRequest, vlc: vlc) { m in showToast(m) }
        }
        // <<< onda5-player
        .onChange(of: vlc.livePaused) { _ in updateNowPlaying() }
        .onChange(of: scenePhase) { phase in
            // Schermo bloccato / app in background: l'audio continua (sessione .playback),
            // la decodifica video si spegne finché non si torna nell'app.
            switch phase {
            case .background: vlc.enterBackground()
            case .active: vlc.enterForeground()
            default: break
            }
        }
    }

    // MARK: - gesti sul video

    private func gestureLayer(_ geo: GeometryProxy) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onTapGesture(count: 2) { (p: CGPoint) in doubleTap(at: p, width: geo.size.width) }
            .onTapGesture { toggleControls() }
            .gesture(
                DragGesture(minimumDistance: 18)
                    .onChanged { v in dragChanged(v, geo) }
                    .onEnded { v in dragEnded(v) }
            )
    }

    private func doubleTap(at p: CGPoint, width: CGFloat) {
        if !live && vlc.seekable {
            if p.x < width * 0.38 { vlc.skip(-10); flashSeek(-1); return }
            if p.x > width * 0.62 { vlc.skip(10); flashSeek(1); return }
        }
        vlc.toggleFillFit()
        showToast(vlc.fit.label)
    }

    private func dragChanged(_ v: DragGesture.Value, _ geo: GeometryProxy) {
        if dragAxis == nil {
            if abs(v.translation.width) > abs(v.translation.height) {
                dragAxis = .horizontal
            } else if v.startLocation.x < geo.size.width / 2 {
                dragAxis = .brightness
                dragStartValue = Float(UIScreen.main.brightness)
            } else {
                dragAxis = .volume
                dragStartValue = SystemVolume.current
            }
        }
        let delta = Float(-v.translation.height / max(geo.size.height * 0.75, 1))
        let value = min(max(dragStartValue + delta, 0), 1)
        switch dragAxis {
        case .brightness?:
            UIScreen.main.brightness = CGFloat(value)
            hud = HUD(icon: "sun.max.fill", value: value)
        case .volume?:
            SystemVolume.set(value)
            hud = HUD(icon: value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: value)
        default:
            break
        }
    }

    private func dragEnded(_ v: DragGesture.Value) {
        if dragAxis == .horizontal, canZap, abs(v.translation.width) > 70 {
            zap(v.translation.width < 0 ? 1 : -1)   // scorri verso sinistra = canale successivo
        }
        dragAxis = nil
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { hud = nil }
        }
    }

    // MARK: - overlay di stato

    /// L'abbonamento ammette una sola connessione (user_info.max_connections = 1).
    private var singleConnection: Bool { app.userInfo?.maxConnections == 1 }

    @ViewBuilder private var statusOverlay: some View {
        if vlc.failed {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle).foregroundStyle(.orange)
                Text("Impossibile riprodurre questo flusso.")
                    .font(.headline)
                if singleConnection {
                    // Con una sola connessione la causa tipica è un altro flusso ancora aperto.
                    Text("Il server rifiuta la connessione: l'abbonamento ne ammette una sola. Chiudi altri dispositivi o trasmissioni (Chromecast, AirPlay, download) e riprova.")
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                } else if live {
                    Text("Se succede con tanti canali, cambia formato (HLS / MPEG-TS) in Impostazioni.")
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                HStack(spacing: 12) {
                    Button { vlc.retryNow() } label: { Label("Riprova", systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent)
                    if singleConnection && CastManager.shared.isCasting {
                        Button {
                            CastManager.shared.disconnect()
                            castTookOver = false
                        } label: { Label("Ferma la TV", systemImage: "tv.slash") }
                            .buttonStyle(.bordered)
                    }
                    if isTimeshifted {
                        Button { returnToLive() } label: {
                            Label("Torna alla diretta", systemImage: "dot.radiowaves.left.and.right")
                        }
                        .buttonStyle(.bordered)
                    } else if canZap {
                        Button { zap(1) } label: { Label("Canale successivo", systemImage: "forward.end.fill") }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(24)
        } else if vlc.buffering {
            VStack(spacing: 12) {
                ProgressView().tint(.white).scaleEffect(1.4)
                if vlc.reconnecting {
                    if singleConnection {
                        // Con una sola connessione un 403 vuol dire quasi sempre "server non ancora libero".
                        Text("Attendo che il server liberi la connessione…")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                        Text("L'abbonamento ammette una sola connessione: dopo un cambio canale il server la libera in qualche decina di secondi.")
                            .font(.caption).foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    } else {
                        Text(vlc.retryCount > 1 ? "Riconnessione… (\(vlc.retryCount))" : "Riconnessione…")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func hudView(_ h: HUD) -> some View {
        VStack(spacing: 10) {
            Image(systemName: h.icon).font(.title2)
            ProgressView(value: Double(h.value)).tint(.white).frame(width: 120)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .allowsHitTesting(false)
    }

    private func seekFlashView(_ geo: GeometryProxy) -> some View {
        HStack {
            if seekFlash > 0 { Spacer() }
            Label(seekFlash < 0 ? "-10 s" : "+10 s",
                  systemImage: seekFlash < 0 ? "gobackward.10" : "goforward.10")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.horizontal, geo.size.width * 0.12)
            if seekFlash < 0 { Spacer() }
        }
        .allowsHitTesting(false)
    }

    private func toastView(_ text: String) -> some View {
        VStack {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 70)
            Spacer()
        }
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
    }

    /// Pannello "Info flusso" in alto a sinistra (aggiornato ogni secondo).
    private func infoPanel(_ i: StreamInfo) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            infoLine("Tipo", "\(i.kind) · \(i.state)")
            infoLine("Video", i.resolution ?? "—")
            if let f = i.frameRate { infoLine("Fotogrammi", f) }
            infoLine("Codec video", i.videoCodec ?? "—")
            infoLine("Audio", i.audio ?? "—")
            infoLine("Bitrate", i.bitrate ?? "—")
            if i.lostPictures > 0 { infoLine("Persi", "\(i.lostPictures) fotogrammi") }
            if let d = i.diag { infoLine("Rete", d) }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.white)
        .padding(10)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 300, alignment: .leading)
    }

    /// In alto a sinistra: bollino "IN DIFFERITA", timer di spegnimento, info flusso.
    private var topLeadingOverlay: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isTimeshifted && !inSystemPlayer { timeshiftBadge }
            if sleepTimer != nil { sleepBadge }
            if showInfo, let info { infoPanel(info) }
        }
        .padding(.top, 56)
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// Bollino arancione "IN DIFFERITA −mm:ss" (ritardo rispetto alla diretta).
    private var timeshiftBadge: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { ctx in
            HStack(spacing: 6) {
                Image(systemName: vlc.livePaused ? "pause.fill" : "clock.arrow.circlepath")
                Text("IN DIFFERITA −\(Self.clock(behindLive(at: ctx.date)))")
            }
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(.black)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.orange, in: Capsule())
        }
    }

    /// Lunetta del timer di spegnimento con il tempo che manca.
    private var sleepBadge: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { ctx in
            HStack(spacing: 5) {
                Image(systemName: "moon.zzz.fill")
                Text(Self.clock(sleepRemaining(at: ctx.date)))
            }
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.black.opacity(0.55), in: Capsule())
        }
    }

    private func infoLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).foregroundStyle(.white.opacity(0.6)).frame(width: 74, alignment: .leading)
            Text(value).lineLimit(2)
        }
    }

    /// Bollino rosso "REC mm:ss" (sempre visibile mentre si registra).
    private func recBadge(_ start: Date) -> some View {
        TimelineView(.periodic(from: start, by: 1)) { ctx in
            HStack(spacing: 6) {
                Circle().fill(.white).frame(width: 8, height: 8)
                Text("REC \(Self.clock(ctx.date.timeIntervalSince(start)))")
                    .font(.caption.weight(.bold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.red, in: Capsule())
        }
        .padding(.top, 56)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .allowsHitTesting(false)
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
                         : String(format: "%02d:%02d", t / 60, t % 60)
    }

    /// Scheda "Prossimo episodio" con conto alla rovescia.
    private func nextEpisodeCard(_ n: Int, _ geo: GeometryProxy) -> some View {
        let next = episodes[epIndex + 1]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Prossimo episodio")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text(next.title)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 8) {
                ProgressView(value: Double(10 - n), total: 10).tint(.white)
                Text("\(n) s").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
            }
            HStack(spacing: 10) {
                Button { playNextEpisode() } label: {
                    Label("Guarda ora", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                Button("Annulla") { cancelNextEpisode() }
                    .buttonStyle(.bordered)
            }
            .padding(.top, 2)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: min(320, max(200, geo.size.width - 32)), alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .dark)
        .padding(.bottom, 64)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    // MARK: - comandi

    private func controls(_ geo: GeometryProxy) -> some View {
        let ins = geo.safeAreaInsets
        return ZStack {
            LinearGradient(colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if !vlc.buffering && !vlc.failed { transport }
                Spacer(minLength: 0)
                bottomBar
            }
            // Le barre restano dentro l'area sicura (insets reali, anche ruotando):
            // niente comandi sotto la Dynamic Island o sull'indicatore Home.
            .padding(.top, max(ins.top, 10))
            .padding(.bottom, max(ins.bottom, 14))
            .padding(.leading, max(ins.leading, 12))
            .padding(.trailing, max(ins.trailing, 12))
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            roundButton("xmark", label: "Chiudi") { dismiss() }
            // >>> onda5-mini
            if canMinimize {
                roundButton("chevron.down", label: "Riduci") { minimize() }
            }
            // <<< onda5-mini

            VStack(alignment: .leading, spacing: 2) {
                Text(currentTitle).font(.headline).lineLimit(1)
                if let p = nowOnAir {
                    Text("\(isTimeshifted ? "In differita" : "Ora"): \(p.title) · \(Fmt.clock(p.start))–\(Fmt.clock(p.stop))")
                        .font(.caption2).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                } else if canZap {
                    Text("Canale \(index + 1) di \(channels.count)")
                        .font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
            }
            .foregroundStyle(.white)
            .allowsHitTesting(false)

            Spacer(minLength: 4)

            if canZap {
                roundButton("list.bullet", label: "Lista canali") {
                    showChannelList.toggle(); scheduleHide()
                }
            }
            if live {
                recordButton
            }
            roundButton("airplayvideo", label: "Trasmetti su TV o auto") { startAirPlay() }
            roundButton(landscape ? "iphone" : "iphone.landscape", label: "Ruota") { rotate() }
            Menu {
                Button { showTracks = true } label: {
                    Label("Audio e sottotitoli", systemImage: "captions.bubble")
                }
                Button { showTuning = true } label: {
                    Label("Velocità e sincronia", systemImage: "speedometer")
                }
                // >>> onda5-player
                Button { toggleAudioOnly() } label: {
                    if vlc.audioOnly {
                        Label("Solo audio", systemImage: "checkmark")
                    } else {
                        Label("Solo audio", systemImage: "speaker.wave.2")
                    }
                }
                // <<< onda5-player
                Button { openChromecast() } label: {
                    Label("Trasmetti a Chromecast", systemImage: "tv.and.mediabox")
                }
                Button { toggleInfo() } label: {
                    if showInfo {
                        Label("Nascondi info flusso", systemImage: "info.circle.fill")
                    } else {
                        Label("Info flusso", systemImage: "info.circle")
                    }
                }
                Button { startPiP() } label: {
                    Label("Picture in Picture", systemImage: "pip.enter")
                }
                sleepMenu
                Section("Formato video") {
                    ForEach(VideoFit.allCases, id: \.self) { f in
                        Button {
                            vlc.applyVideoFit(f); showToast(f.label)
                        } label: {
                            if f == vlc.fit { Label(f.label, systemImage: "checkmark") } else { Text(f.label) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Altre opzioni")
        }
    }

    /// Registra la diretta (rosso pieno mentre registra).
    private var recordButton: some View {
        Button { toggleRecording() } label: {
            Image(systemName: vlc.recording ? "stop.circle.fill" : "record.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(vlc.recording ? Color.red : Color.white)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(vlc.recording ? "Ferma registrazione" : "Registra")
    }

    private var transport: some View {
        let crowded = canGoBack || hasNextEpisode
        return HStack(spacing: crowded ? 32 : 44) {
            if live {
                if canGoBack {
                    Button { zapBack() } label: { Image(systemName: "arrow.uturn.backward") }
                        .accessibilityLabel("Canale precedente")
                }
                if canZap {
                    Button { zap(-1) } label: { Image(systemName: "backward.end.fill") }
                        .accessibilityLabel("Canale prima nella lista")
                }
            } else {
                Button { vlc.skip(-10); scheduleHide() } label: { Image(systemName: "gobackward.10") }
            }
            Button { vlc.toggle(); scheduleHide() } label: {
                Image(systemName: vlc.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 46))
                    .frame(width: 64, height: 64)
            }
            if live {
                if canZap {
                    Button { zap(1) } label: { Image(systemName: "forward.end.fill") }
                        .accessibilityLabel("Canale successivo")
                }
            } else {
                Button { vlc.skip(30); scheduleHide() } label: { Image(systemName: "goforward.30") }
                if hasNextEpisode {
                    Button { playNextEpisode() } label: { Image(systemName: "forward.end.fill") }
                        .accessibilityLabel("Episodio successivo")
                }
            }
        }
        .font(.title)
        .foregroundStyle(.white)
        .shadow(radius: 6)
    }

    @ViewBuilder private var bottomBar: some View {
        if !live {
            HStack(spacing: 10) {
                Text(vlc.elapsed).font(.caption).monospacedDigit()
                    .foregroundStyle(.white).allowsHitTesting(false)
                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubValue : vlc.position },
                        set: { scrubValue = $0 }
                    ),
                    in: 0...1,
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if editing { scrubValue = vlc.position }
                        else { vlc.seek(fraction: scrubValue) }
                        scheduleHide()
                    }
                )
                .tint(.white)
                .disabled(!vlc.seekable)
                Text(vlc.remaining).font(.caption).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8)).allowsHitTesting(false)
            }
        } else {
            HStack(spacing: 8) {
                if isTimeshifted {
                    pillButton("Torna alla diretta", icon: "dot.radiowaves.left.and.right") {
                        returnToLive(); scheduleHide()
                    }
                } else {
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 8, height: 8)
                        Text("DIRETTA").font(.caption2).bold()
                    }
                    .allowsHitTesting(false)
                }
                Spacer(minLength: 4)
                if canCatchup {
                    pillButton("−15 min", icon: "gobackward") { rewindArchive(minutes: 15) }
                    pillButton("−5 min", icon: "gobackward") { rewindArchive(minutes: 5) }
                } else if canZap && !isTimeshifted {
                    Text("Scorri ← → per cambiare canale")
                        .font(.caption2).foregroundStyle(.white.opacity(0.6))
                        .allowsHitTesting(false)
                }
                // >>> onda5-player
                if canZap {
                    pillButton("123", icon: "circle.grid.3x3.fill") {
                        showChannelList = false
                        showControls = false
                        showKeypad = true
                    }
                    .accessibilityLabel("Tastierino numerico")
                }
                // <<< onda5-player
            }
            .foregroundStyle(.white)
        }
    }

    /// Pulsantino a capsula della barra in basso (differita / archivio).
    private func pillButton(_ text: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
        }
    }

    /// Sottomenu "Timer di spegnimento" (nel menu "…").
    private var sleepMenu: some View {
        Menu {
            Button { setSleep(minutes: nil) } label: {
                if sleepTimer == nil { Label("Spento", systemImage: "checkmark") } else { Text("Spento") }
            }
            ForEach([15, 30, 60, 90], id: \.self) { m in
                Button { setSleep(minutes: m) } label: {
                    if sleepChoice == m { Label("\(m) min", systemImage: "checkmark") } else { Text("\(m) min") }
                }
            }
            Button { setSleepAtEnd() } label: {
                if sleepChoice == -1 { Label("Fine programma", systemImage: "checkmark") } else { Text("Fine programma") }
            }
            .disabled(live ? nowOnAir == nil : vlc.durationSeconds <= 0)
        } label: {
            if sleepTimer != nil {
                Label("Timer di spegnimento · \(Self.clock(sleepRemaining(at: Date())))", systemImage: "moon.zzz.fill")
            } else {
                Label("Timer di spegnimento", systemImage: "moon.zzz")
            }
        }
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }

    // MARK: - comandi delle piattaforme

    /// Video in alto con la pagina sotto: nascosti i comandi, la pagina resta.
    private func pageStays(_ geo: GeometryProxy) -> Bool {
        skin != nil && videoOnTop(geo) && !vpnGate && airPlay == nil && pipLaunch == nil
    }
    private func videoOnTop(_ geo: GeometryProxy) -> Bool { skinVideoTop && geo.size.height > geo.size.width }

    private func skinContext(_ skin: PlayerSkin, _ geo: GeometryProxy) -> PlayerSkinContext {
        let ins = geo.safeAreaInsets
        let channel = live && index < channels.count ? channels[index] : nil
        let now = nowOnAir
        let channelName: String = channel.map { PlatformBuilder.channelName($0.name) } ?? currentTitle
        // Valori con il loro tipo, uno per volta: dentro la chiamata il compilatore ci metterebbe troppo.
        let progress: Double?, name: String, detail: String?, elapsed: String, total: String
        if live {
            progress = now?.progress(at: Date().addingTimeInterval(-behindLive()))
            name = now?.title ?? channelName
            detail = now == nil ? nil : channelName
            elapsed = now.map { Fmt.clock($0.start) } ?? ""
            total = now.map { Fmt.clock($0.stop) } ?? ""
        } else {
            progress = isScrubbing ? scrubValue : vlc.position
            name = skin.heading ?? currentTitle
            detail = skin.heading == nil ? nil : currentTitle
            elapsed = vlc.elapsed
            total = PlayerSkinContext.clock(vlc.durationSeconds)
        }
        let previous: Bool = !live && epIndex > 0 && !episodes.isEmpty
        let after: EPGProgram? = channel.flatMap { app.epg.next(for: $0.epgChannelId) }
        let margins = EdgeInsets(top: max(ins.top, 12), leading: max(ins.leading, 18), bottom: max(ins.bottom, 14), trailing: max(ins.trailing, 18))
        return PlayerSkinContext(
            platform: skin.platform, app: app, title: skin.title,
            name: name, detail: detail,
            live: live, playing: vlc.playing, waiting: vlc.buffering || vlc.failed, shown: showControls,
            position: progress,
            elapsed: elapsed, remaining: live ? "" : vlc.remaining, total: total,
            duration: live ? 0 : vlc.durationSeconds, seekable: !live && vlc.seekable,
            hasNext: hasNextEpisode, hasPrevious: previous,
            episodes: episodes, episodeIndex: epIndex, channels: channels, channelIndex: index,
            nextProgram: after,
            canRestartLive: canCatchup && now != nil, behindLive: isTimeshifted,
            rate: vlc.rate, recording: vlc.recording, canMinimize: canMinimize,
            insets: margins,
            close: { dismiss() },
            toggle: { vlc.toggle(); scheduleHide() },
            skip: { s in vlc.skip(s); scheduleHide() },
            scrub: { p in
                if let p { isScrubbing = true; scrubValue = p; return }
                guard isScrubbing else { return }
                vlc.seek(fraction: scrubValue)
                isScrubbing = false
                scheduleHide()
            },
            next: { playNextEpisode() },
            previous: { playEpisode(at: epIndex - 1) },
            playEpisode: { i in skinHold = false; playEpisode(at: i) },
            restart: {
                if live {
                    guard canCatchup, let p = nowOnAir else { return }
                    playArchive(from: p.start, message: "Dall'inizio del programma")
                } else {
                    vlc.seek(seconds: 0)
                    showToast("Dall'inizio")
                }
                scheduleHide()
            },
            goLive: { returnToLive(); scheduleHide() },
            zap: { d in zap(d) },
            showChannels: { showChannelList.toggle(); scheduleHide() },
            record: { toggleRecording() },
            tracks: { showTracks = true },
            tuning: { showTuning = true },
            setRate: { r in vlc.setRate(r); showToast("Velocità \(PlayerSkinContext.label(r))"); scheduleHide() },
            airPlay: { startAirPlay() },
            chromecast: { openChromecast() },
            pip: { startPiP() },
            minimize: { minimize() },
            fit: { vlc.toggleFillFit(); showToast(vlc.fit.label); scheduleHide() },
            hold: { on in skinHold = on; if on { hideTask?.cancel() } else { scheduleHide() } },
            say: { t in showToast(t) },
            videoOnTop: { on in if skinVideoTop != on { skinVideoTop = on } },
            leave: { r in
                PlatformStore.shared.leavePlayer(to: r, on: skin.platform)
                dismiss()
            })
    }

    /// Un episodio qualunque della coda (elenco episodi nei comandi delle piattaforme).
    private func playEpisode(at i: Int) {
        guard !live, !vpnGate, episodes.indices.contains(i), i != epIndex else { return }
        epTarget = i
        playNextEpisode()
    }

    private func openChromecast() {
        // Stesse regole di AirPlay: canale Xtream in HLS, altrimenti il flusso in riproduzione.
        let src = (live && index < channels.count) ? app.client?.castURL(live: channels[index]) : vlc.sourceURL
        chromecast = ChromecastLaunch(url: src ?? vlc.sourceURL ?? url, start: live ? 0 : vlc.currentSeconds)
    }

    // MARK: - lista canali laterale

    private func channelPanel(_ geo: GeometryProxy) -> some View {
        HStack(spacing: 0) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { showChannelList = false; scheduleHide() }
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(channels.enumerated()), id: \.offset) { i, ch in
                        Button {
                            showChannelList = false
                            zap(i - index)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(i + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, alignment: .trailing)
                                Poster(url: ch.icon, width: 40, height: 40, corner: 6, contentMode: .fit)
                                Text(ch.name).lineLimit(1)
                                Spacer(minLength: 0)
                                if i == index {
                                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .id(i)
                        .listRowBackground(i == index ? Color.accentColor.opacity(0.25) : Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onAppear { proxy.scrollTo(index, anchor: .center) }
            }
            .frame(width: min(340, geo.size.width * 0.86))
            .background(.ultraThinMaterial)
            .environment(\.colorScheme, .dark)
        }
    }

    // MARK: - azioni

    /// Programma in onda sul canale corrente (dalla guida TV, se scaricata).
    /// In differita è quello che si sta guardando, non quello in onda adesso.
    private var nowOnAir: EPGProgram? {
        guard live, index < channels.count else { return nil }
        return app.epg.current(for: channels[index].epgChannelId, at: Date().addingTimeInterval(-behindLive()))
    }

    // MARK: - lettore di sistema (AirPlay, Picture in Picture)

    /// URL che il lettore di sistema sa aprire (HLS/MP4), nil se il flusso non è compatibile.
    private func systemPlayerURL() -> URL? {
        if live, index < channels.count {
            // Canale Xtream: versione HLS; canale M3U: il suo indirizzo diretto (se HLS/MP4).
            return app.client?.castURL(live: channels[index]).flatMap { AirPlayPlayerView.compatibleURL($0) }
        }
        return vlc.sourceURL.flatMap { AirPlayPlayerView.compatibleURL($0) }
    }

    private func showIncompatibleToast() {
        showToast(live ? "Questo canale non si può trasmettere: solo sull'iPhone"
                       : "MKV/AVI non si possono trasmettere: solo sull'iPhone")
    }

    /// Ferma VLC prima di passare al lettore di sistema.
    private func enterSystemPlayer() {
        finishRecording()
        cancelNextEpisode()
        zapTask?.cancel(); zapTask = nil      // uno zapping in sospeso riaprirebbe VLC dietro il lettore di sistema
        archiveTask?.cancel(); archiveTask = nil
        // Un solo lettore esterno alla volta: se la TV (Chromecast) sta trasmettendo, fermala.
        if CastManager.shared.isCasting { CastManager.shared.disconnect() }
        castTookOver = false
        vlc.stop()
        showControls = false
        // Il lettore di sistema pubblica da sé "In riproduzione": il servizio si fa da parte.
        NowPlayingService.shared.deactivate()
    }

    /// Passa al lettore di sistema per AirPlay (TV, o schermo dell'auto da fermi).
    private func startAirPlay() {
        guard let u = systemPlayerURL() else { showIncompatibleToast(); return }
        let pos = live ? 0 : vlc.currentSeconds
        pauseDownloadsIfSingleConnection()      // un download partito nel frattempo toglierebbe la connessione alla TV
        enterSystemPlayer()
        airPlay = AirPlayLaunch(url: u, start: pos)
    }

    /// Picture in Picture: VLC non lo supporta, quindi si passa al lettore di sistema
    /// (stesse regole di compatibilità di AirPlay) che avvia subito il PiP.
    private func startPiP() {
        guard PiPPlayerView.isSupported else {
            showToast("Picture in Picture non disponibile su questo dispositivo")
            return
        }
        guard let u = systemPlayerURL() else { showIncompatibleToast(); return }
        let pos = live ? 0 : vlc.currentSeconds
        pauseDownloadsIfSingleConnection()      // un download partito nel frattempo toglierebbe la connessione alla TV
        enterSystemPlayer()
        pipLaunch = AirPlayLaunch(url: u, start: pos)
    }

    /// Chiusura di AirPlay o PiP: torna al lettore VLC sull'iPhone. In diretta sul canale
    /// mostrato, nei film dal punto raggiunto (o da prima, se il lettore non è partito).
    private func returnFromSystemPlayer(_ secs: Double, start: Double) {
        airPlay = nil
        pipLaunch = nil
        archiveStart = nil
        archiveEnd = nil
        if live, index < channels.count, app.client?.playbackURL(live: channels[index]) != nil {
            openLive(index)
            if singleConnection {
                showToast("Il server sta liberando la connessione della TV: ripresa tra pochi secondi")
            }
        } else {
            vlc.retryNow(at: live ? nil : (secs > 5 ? secs : start))
        }
        // Il lettore di sistema ha lasciato "In riproduzione": torna a VLC.
        registerRemote()
    }

    // MARK: - differita (pausa della diretta, archivio)

    /// Secondi dietro la diretta: pausa/differita di VLC oppure posizione nell'archivio.
    private func behindLive(at now: Date = Date()) -> TimeInterval {
        guard live else { return 0 }
        if let a = archiveStart {
            return max(0, now.timeIntervalSince(a) - vlc.currentSeconds)
        }
        return vlc.secondsBehindLive(at: now)
    }

    /// Apre in diretta il canale `i` della lista (zapping, ritorno alla diretta).
    private func openLive(_ i: Int, resetTuning: Bool = true) {
        guard i < channels.count, let u = app.client?.playbackURL(live: channels[i]) else { return }
        archiveTask?.cancel(); archiveTask = nil
        archiveStart = nil
        archiveEnd = nil
        vlc.switchTo(url: u, live: true, resetTuning: resetTuning)
        UserDefaults.standard.set(channels[i].streamId, forKey: "lastLiveChannel")
        commitChannel(i)
    }

    /// "Torna alla diretta": riapre il canale dal vivo (fine della differita).
    private func returnToLive(_ message: String? = nil) {
        archiveTask?.cancel(); archiveTask = nil
        if index < channels.count, app.client?.playbackURL(live: channels[index]) != nil {
            openLive(index, resetTuning: false)
        } else {
            archiveStart = nil
            archiveEnd = nil
            vlc.switchTo(url: url, live: true, resetTuning: false)
        }
        if let message { showToast(message) }
        updateNowPlaying()
    }

    /// −5 / −15 min rispetto al punto che si sta guardando (archivio del canale).
    private func rewindArchive(minutes: Int) {
        let target = Date().addingTimeInterval(-behindLive() - Double(minutes * 60))
        playArchive(from: target, message: "−\(minutes) min · dall'archivio")
        scheduleHide()
    }

    /// Riproduce l'archivio (catchup) del canale da `target` fino ad adesso: a fine file
    /// si chiede il pezzo successivo, o si torna dal vivo se manca poco (handleEnded).
    private func playArchive(from target: Date, message: String?) {
        guard canCatchup, let c = app.client else {
            returnToLive("Archivio non disponibile: di nuovo in diretta")
            return
        }
        let i = index
        let ch = channels[i]
        let now = Date()
        // Almeno un minuto indietro, al massimo quanto conserva l'archivio del canale.
        let oldest = now.addingTimeInterval(-Double(max(1, ch.tvArchiveDuration)) * 86_400)
        let when = max(min(target, now.addingTimeInterval(-60)), oldest)
        // Il catchup Xtream parte al minuto (yyyy-MM-dd:HH-mm): i secondi si recuperano col salto iniziale.
        let minuteStart = Date(timeIntervalSince1970: floor(when.timeIntervalSince1970 / 60) * 60)
        let offset = when.timeIntervalSince(minuteStart)
        let minutes = max(1, Int(ceil(now.timeIntervalSince(minuteStart) / 60)))
        finishRecording()
        zapTask?.cancel(); zapTask = nil
        archiveTask?.cancel()
        archiveTask = Task { @MainActor in
            let u = await c.catchupURL(streamId: ch.streamId, start: minuteStart, durationMinutes: minutes)
            guard !Task.isCancelled, index == i else { return }
            archiveTask = nil
            guard let u else {
                returnToLive("Archivio non disponibile: di nuovo in diretta")
                return
            }
            archiveStart = minuteStart
            archiveEnd = now
            // On-demand per VLC: la pausa è una pausa vera e le cadute riprendono dal punto raggiunto.
            vlc.switchTo(url: u, live: false, startSeconds: offset, resetTuning: false)
            if let message { showToast(message) }
            updateNowPlaying()
        }
    }

    /// La differita di VLC non si può riprendere (il server ha chiuso durante la pausa):
    /// dall'archivio se il canale lo ha, altrimenti di nuovo in diretta con un avviso.
    private func timeshiftLost(_ behind: TimeInterval) {
        guard live, didBegin, !inSystemPlayer else { return }
        if canCatchup && behind >= 60 {
            playArchive(from: Date().addingTimeInterval(-behind), message: "Ripresa dall'archivio del canale")
        } else {
            returnToLive("Pausa troppo lunga: di nuovo in diretta")
        }
    }

    private func zap(_ delta: Int) {
        guard canZap, delta != 0 else { return }
        finishRecording()
        archiveTask?.cancel(); archiveTask = nil
        let n = channels.count
        index = ((index + delta) % n + n) % n
        let target = index
        let ch = channels[target]
        currentTitle = ch.name
        showToast("\(ChannelKeypad.displayNumber(of: ch, position: target)) · \(ch.name)")
        // Breve attesa: premendo più volte di fila si salta ai canali successivi
        // senza aprire ogni flusso intermedio.
        zapTask?.cancel()
        // Con una sola connessione si aspetta di più: ogni flusso intermedio aperto
        // terrebbe occupato il server per 10–40 s.
        let wait: UInt64 = singleConnection ? 900_000_000 : 350_000_000
        zapTask = Task {
            try? await Task.sleep(nanoseconds: wait)
            guard !Task.isCancelled else { return }
            openLive(target)
        }
        scheduleHide()
    }

    /// Torna al canale guardato prima di quello attuale.
    private func zapBack() {
        guard canGoBack, let p = previousIndex else { return }
        zap(p - index)
    }

    /// Un canale è partito davvero: aggiorna "canale precedente", recenti e schermata di blocco.
    private func commitChannel(_ i: Int) {
        guard i < channels.count else { return }
        if let p = playingIndex, p != i { previousIndex = p }
        playingIndex = i
        app.playingLiveStreamID = channels[i].streamId
        app.noteRecentChannel(channels[i].streamId)
        updateNowPlaying()
    }

    // MARK: - episodio successivo

    /// Fine vera del contenuto on-demand (segnalata da VLC).
    private func handleEnded() {
        if live {
            // Fine del pezzo d'archivio: l'archivio arriva solo al momento della richiesta,
            // quindi si è ancora indietro. Si chiede il pezzo successivo dal punto raggiunto;
            // si torna in diretta solo se manca meno di un minuto.
            if didBegin, archiveStart != nil, !inSystemPlayer {
                let b = max(0, Date().timeIntervalSince(archiveEnd ?? Date()))
                if canCatchup && b >= 60 {
                    playArchive(from: Date().addingTimeInterval(-b), message: nil)
                } else {
                    returnToLive("Hai raggiunto la diretta")
                }
            }
            return
        }
        guard didBegin else { return }
        // Visto fino in fondo: niente ripresa a fine titoli la prossima volta.
        if let k = currentResumeKey, vlc.durationSeconds > 0 {
            app.markWatched(k, duration: vlc.durationSeconds)
            app.commitResume()
            currentEnded = true
        }
        // Timer "Fine programma": si spegne qui, niente episodio successivo.
        if case .contentEnd? = sleepTimer {
            performSleep()
            return
        }
        if hasNextEpisode {
            // Solo in background (schermo bloccato): niente conto alla rovescia (l'app verrebbe sospesa
            // appena l'audio si ferma), si passa subito all'episodio successivo.
            if UIApplication.shared.applicationState != .background { startNextCountdown() }
            else { playNextEpisode() }
        }
    }

    private func startNextCountdown() {
        nextTask?.cancel()
        nextCountdown = 10
        nextTask = Task {
            var n = 10
            while n > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                n -= 1
                nextCountdown = n
            }
            playNextEpisode()
        }
    }

    private func cancelNextEpisode() {
        nextTask?.cancel(); nextTask = nil
        nextCountdown = nil
    }

    /// Passa all'episodio successivo della coda (fine puntata, "Guarda ora" o pulsante).
    private func playNextEpisode(skipVPN: Bool = false) {
        let target = epTarget ?? epIndex + 1
        guard !live, episodes.indices.contains(target), !vpnGate else { return }
        cancelNextEpisode()
        // Controllo VPN anche qui: l'episodio successivo può essere in streaming
        // anche se quello attuale era un file scaricato (o la VPN si è spenta nel frattempo).
        if !skipVPN {
            let vpn = VPNMonitor.shared
            if vpn.needsGate(for: episodes[target].url) && (vpn.mode == .block || !vpnWarned) {
                vpnWarned = true
                vlc.pause()
                showControls = false
                vpnGateNext = true
                vpnGate = true
                return
            }
        }
        // Salva la posizione di quello attuale (se non è già arrivato in fondo).
        if let k = currentResumeKey, !currentEnded {
            let s = vlc.currentSeconds
            if s > 5 { app.setResume(k, seconds: s, duration: vlc.durationSeconds) }
        }
        app.commitResume()
        epIndex = target
        epTarget = nil
        let next = episodes[epIndex]
        next.onStart()
        currentTitle = next.title
        setResumeKey(next.resumeKey)
        currentEnded = false
        let start = app.resumePosition(next.resumeKey)
        VLCController.activateAudioSession()   // a schermo bloccato la sessione può essere stata disattivata a fine puntata
        vlc.switchTo(url: next.url, live: false, startSeconds: start)
        registerRemote()       // aggiorna "successivo" sulla schermata di blocco
        showToast(next.title)
        scheduleHide()
    }

    private func setResumeKey(_ k: String?) {
        currentResumeKey = k
        vlc.resumeKey = k
    }

    // MARK: - registrazione

    private func toggleRecording() {
        if vlc.recording { finishRecording(); return }
        // La registrazione precedente si sta ancora chiudendo (flusso caduto/riaperto):
        // la sua chiusura userebbe i dati di quella nuova.
        guard recSession == nil else {
            showToast("Salvataggio della registrazione precedente…")
            return
        }
        guard live, didBegin, !vlc.failed, !vlc.buffering else {
            showToast("Attendi che il canale sia partito")
            return
        }
        let session = RecordingPaths.newSession()
        if vlc.startRecording(in: session) {
            recStart = Date()
            recChannel = currentTitle
            recSession = session
            showToast("Registrazione avviata")
        } else {
            try? FileManager.default.removeItem(at: session)
            showToast("Impossibile registrare questo flusso")
        }
        scheduleHide()
    }

    /// Ferma la registrazione (pulsante, zapping, AirPlay, chiusura) e la salva.
    private func finishRecording(notify: Bool = true) {
        guard let start = recStart, let session = recSession else { return }
        let channel = recChannel
        recStart = nil
        recSession = nil
        let save: (String?) -> Void = { path in
            Task { @MainActor in
                saveRecording(session: session, path: path, channel: channel, start: start, notify: notify)
            }
        }
        if vlc.recording {
            vlc.stopRecording(completion: save)
        } else {
            // VLC l'ha già chiusa da solo: lascia un attimo per finire di scrivere il file.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { save(nil) }
        }
    }

    /// VLC ha chiuso la registrazione da solo (flusso caduto o riaperto).
    private func recordingInterrupted(_ path: String?) {
        guard !vlc.recording, let start = recStart, let session = recSession else { return }
        let channel = recChannel
        recStart = nil
        recSession = nil
        saveRecording(session: session, path: path, channel: channel, start: start, notify: true)
    }

    private func saveRecording(session: URL, path: String?, channel: String, start: Date, notify: Bool) {
        let saved = RecordingStore.shared.finalize(session: session, producedPath: path,
                                                   channel: channel, start: start)
        guard notify else { return }
        showToast(saved != nil ? "Registrazione salvata in Download" : "Registrazione non riuscita")
    }

    // MARK: - info flusso, schermata di blocco

    private func toggleInfo() {
        showInfo.toggle()
        info = showInfo ? vlc.streamInfo() : nil
    }

    /// Film/episodio in AirPlay o PiP: VLC è fermo e non aggiorna la ripresa, quindi
    /// il punto raggiunto si legge dal lettore di sistema (ogni secondo e alla chiusura).
    private func saveSystemPlayerResume() {
        guard inSystemPlayer, !live, didBegin, let k = currentResumeKey,
              let sys = AirPlayPlaybackModel.active else { return }
        let s = sys.currentSeconds
        let d = sys.player.currentItem?.duration.seconds ?? 0
        if s > 5 { app.setResume(k, seconds: s, duration: d.isFinite ? d : 0) }
    }

    /// Aggiornamenti periodici: info flusso e "In riproduzione".
    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                if showInfo { info = vlc.streamInfo() }
                updateNowPlaying()
                saveSystemPlayerResume()
                checkSleepTimer()
            }
        }
    }

    /// Comandi della schermata di blocco / Centro di Controllo / cuffie.
    private func registerRemote() {
        guard didBegin, !inSystemPlayer else { return }
        let ctl = vlc
        var c = NowPlayingService.Commands(
            play: { ctl.play() },
            pause: { ctl.pause() },
            toggle: { ctl.toggle() }
        )
        if !live {
            c.skip = { secs in ctl.skip(Int32(secs.rounded())) }
            c.seek = { secs in ctl.seek(seconds: secs) }
            if hasNextEpisode {
                c.next = { Task { @MainActor in playNextEpisode() } }
            }
        } else if canZap {
            c.next = { Task { @MainActor in zap(1) } }
            c.previous = { Task { @MainActor in zap(-1) } }
        }
        NowPlayingService.shared.activate(c)

        // Telecomando su Apple Watch: stesse azioni, più stop (chiude il player) e volume.
        var h = PlayerRemote.Handlers(
            playPause: { ctl.toggle() },
            stop: { onFinalClose?(); dismiss() }
        )
        h.volume = { dir in
            let step: Float = 1.0 / 16.0
            SystemVolume.set(min(max(SystemVolume.current + Float(dir) * step, 0), 1))
        }
        if !live {
            if hasNextEpisode { h.next = { Task { @MainActor in playNextEpisode() } } }
        } else if canZap {
            h.next = { Task { @MainActor in zap(1) } }
            h.previous = { Task { @MainActor in zap(-1) } }
        }
        PlayerRemote.shared.attach(h)

        updateNowPlaying()
    }

    private func updateNowPlaying() {
        guard didBegin, !inSystemPlayer else { return }
        PlayerRemote.shared.report(title: currentTitle, playing: vlc.playing, live: live)
        guard NowPlayingService.shared.isActive else { return }
        let logo: String? = (live && index < channels.count) ? channels[index].icon : nil
        var subtitle: String? = live ? (nowOnAir?.title ?? "Diretta") : nil
        if isTimeshifted {
            // Schermata di blocco: anche lì si vede che non è la diretta.
            let tag = "In differita −" + Self.clock(behindLive())
            subtitle = nowOnAir.map { "\(tag) · \($0.title)" } ?? tag
        }
        NowPlayingService.shared.update(
            title: currentTitle, subtitle: subtitle, live: live,
            elapsed: vlc.currentSeconds, duration: vlc.durationSeconds,
            playing: vlc.playing, rate: vlc.rate, artworkURL: logo)
        // >>> onda5-system: Live Activity / Dynamic Island (solo diretta; si aggiorna solo se cambia qualcosa).
        LiveActivityManager.shared.playerUpdate(
            live: live, channelName: currentTitle,
            channelNumber: (live && index < channels.count) ? channels[index].number : nil,
            program: nowOnAir, paused: vlc.livePaused, recording: recStart != nil,
            behindLive: isTimeshifted ? behindLive() : 0, logoURL: logo)
        // <<< onda5-system
    }

    // MARK: - timer di spegnimento

    /// Istante in cui spegnere (nil = timer spento). "Fine programma" in diretta tiene
    /// conto della differita.
    private var sleepDeadline: Date? {
        switch sleepTimer {
        case .at(let d)?: return d
        case .programEnd(let stop)?: return stop.addingTimeInterval(behindLive())
        case .contentEnd(let d)?: return d
        case nil: return nil
        }
    }

    private func sleepRemaining(at now: Date) -> TimeInterval {
        guard let d = sleepDeadline else { return 0 }
        return max(0, d.timeIntervalSince(now))
    }

    /// Fine stimata del film/episodio in VLC (tiene conto della velocità).
    private func contentEndEstimate() -> Date? {
        let d = vlc.durationSeconds
        guard d > 0 else { return nil }
        let rate = max(Double(vlc.rate), 0.25)
        return Date().addingTimeInterval(max(0, d - vlc.currentSeconds) / rate)
    }

    /// 15/30/60/90 minuti, o nil = "Spento".
    private func setSleep(minutes: Int?) {
        guard let m = minutes else {
            if sleepTimer != nil { showToast("Timer di spegnimento disattivato") }
            sleepTimer = nil
            sleepChoice = nil
            return
        }
        sleepTimer = .at(Date().addingTimeInterval(Double(m) * 60))
        sleepChoice = m
        showToast("Spegnimento tra \(m) min")
    }

    /// "Fine programma": diretta = fine del programma della guida TV, on demand = fine del contenuto.
    private func setSleepAtEnd() {
        if live {
            guard let p = nowOnAir else {
                showToast("Guida TV non disponibile per questo canale")
                return
            }
            sleepTimer = .programEnd(p.stop)
            sleepChoice = -1
            showToast("Spegnimento a fine programma (\(Fmt.clock(p.stop)))")
        } else {
            guard let e = contentEndEstimate() else {
                showToast("Durata non disponibile")
                return
            }
            sleepTimer = .contentEnd(e)
            sleepChoice = -1
            showToast(episodes.isEmpty ? "Spegnimento a fine film" : "Spegnimento a fine episodio")
        }
    }

    /// Ogni secondo (anche a schermo bloccato, finché c'è audio): aggiorna la stima e scatta.
    private func checkSleepTimer() {
        guard sleepTimer != nil, !sleepFading else { return }
        // Stima aggiornata anche in pausa: il tempo non avanza, la scadenza si sposta con l'orologio.
        if case .contentEnd? = sleepTimer {
            if inSystemPlayer {
                if let sys = AirPlayPlaybackModel.active {
                    let d = sys.player.currentItem?.duration.seconds ?? 0
                    if d.isFinite, d > 0 {
                        sleepTimer = .contentEnd(Date().addingTimeInterval(max(0, d - sys.currentSeconds)))
                    }
                }
            } else if let e = contentEndEstimate() {
                sleepTimer = .contentEnd(e)
            }
        }
        if let d = sleepDeadline, d <= Date() { performSleep() }
    }

    /// Scadenza: volume a zero in ~5 s, stop, chiusura del player.
    private func performSleep() {
        // onda5-fix: in passaggio al mini il timer lo gestisce MiniPlayerCenter.
        guard !sleepFading, miniHandOff == nil else { return }
        sleepFading = true
        sleepTimer = nil
        sleepChoice = nil
        cancelNextEpisode()
        if let sys = AirPlayPlaybackModel.active, inSystemPlayer {
            sys.fadeOut(seconds: 5) { finishSleep() }
        } else {
            vlc.fadeOut(seconds: 5) { Task { @MainActor in finishSleep() } }
        }
    }

    private func finishSleep() {
        // Player già chiuso durante la dissolvenza (teardown stacca onEnded): il lettore
        // può essere tornato al multischermo, non va fermato.
        // onda5-fix: anche se il lettore è passato al mini (che riaggancia onEnded).
        guard miniHandOff == nil, vlc.onEnded != nil else { sleepFading = false; return }
        // Salva il punto raggiunto prima di fermare (dopo lo stop VLC non lo sa più).
        saveSystemPlayerResume()
        if !live, didBegin, !inSystemPlayer, let k = currentResumeKey, !currentEnded {
            let s = vlc.currentSeconds
            if s > 5 { app.setResume(k, seconds: s, duration: vlc.durationSeconds) }
        }
        AirPlayPlaybackModel.active?.stop()
        vlc.stop()
        vlc.restoreVolume()
        // In background l'audio si ferma del tutto: la sessione si libera per le altre app.
        if UIApplication.shared.applicationState == .background {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        sleepFading = false
        onFinalClose?()
        dismiss()
    }

    private func flashSeek(_ dir: Int) {
        seekFlash = dir
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if seekFlash == dir { seekFlash = 0 }
        }
    }

    private func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { withAnimation { toast = nil } }
        }
    }

    private func rotate() {
        landscape.toggle()
        OrientationLock.set(landscape ? .landscape : .portrait)
        scheduleHide()
    }

    private func startPlayback() {
        guard !started else { return }
        started = true
        if skin != nil, UIDevice.current.userInterfaceIdiom == .phone {
            landscape = true                    // teardown rimette il verticale
            OrientationLock.set(.landscape)
        } else if PlatformStore.shared.open != nil {
            // Comandi normali sopra una piattaforma (che sta solo in verticale): qui si ruota come sempre.
            OrientationLock.set(.allButUpsideDown)
        }
        // >>> onda5-mini
        // Prima di agganciare le chiusure al lettore: il mini stacca le sue.
        continuingFromMini = MiniPlayerCenter.shared.consumeClaim(vlc)
        if continuingFromMini {
            if let d = MiniPlayerCenter.shared.takeSleepDeadline() { sleepTimer = .at(d) }
        } else {
            MiniPlayerCenter.shared.prepareForNewPlayback()   // un altro contenuto: il mini si ferma
        }
        // <<< onda5-mini
        index = channels.isEmpty ? 0 : min(max(channelIndex, 0), channels.count - 1)
        epIndex = episodes.isEmpty ? 0 : min(max(episodeIndex, 0), episodes.count - 1)
        currentTitle = title
        setResumeKey(resumeKey)
        // Lo schermo resta acceso solo mentre VLC va (keepsScreenOn → ScreenWake).
        VLCController.activateAudioSession()
        let a = app, lv = live, ctl = vlc
        // La chiave si legge dal controller a ogni avanzamento: cambia con l'episodio successivo.
        vlc.onTick = { [weak ctl] secs, dur in
            guard !lv, let k = ctl?.resumeKey else { return }
            Task { @MainActor in a.setResume(k, seconds: secs, duration: dur) }
        }
        vlc.onEnded = { Task { @MainActor in handleEnded() } }
        vlc.onRecordingStopped = { path in Task { @MainActor in recordingInterrupted(path) } }
        vlc.onTimeshiftLost = { behind in Task { @MainActor in timeshiftLost(behind) } }

        // Controllo VPN prima di aprire un flusso di rete (i file locali non passano di qui).
        let vpn = VPNMonitor.shared
        vpn.refresh()
        // Lettore adottato dal multischermo: il controllo VPN è già stato fatto lì.
        let adoptedOK = adoptedPlayer.map { $0 === vlc && $0.canHandOver(url: url) } ?? false
        if !adoptedOK, !continuingFromMini, vpn.needsGate(for: url) {
            showControls = false
            vpnWarned = true
            vpnGate = true
            return
        }
        beginPlayback()
    }

    /// Avvio vero della riproduzione (subito, o quando il controllo VPN dà il via).
    private func beginPlayback() {
        vpnGate = false
        guard !didBegin else { return }
        didBegin = true
        let start = (!live && currentResumeKey != nil) ? app.resumePosition(currentResumeKey!) : 0
        pauseDownloadsIfSingleConnection()
        // Flusso di rete aperto: con una sola connessione la coda dei download aspetta.
        if !url.isFileURL { DownloadManager.shared.beginPlayback(screenWakeKey) }
        // >>> onda5-mini
        if continuingFromMini {
            vlc.prepareForFullScreen()            // dal mini-lettore: stesso flusso (diretta o film), continua
        } else
        // <<< onda5-mini
        if let a = adoptedPlayer, a === vlc, a.canHandOver(url: url) {
            vlc.prepareForFullScreen()            // stesso flusso del riquadro: continua
        } else if adoptedPlayer != nil {
            vlc.switchTo(url: url, live: live)    // lettore prestato non più utilizzabile: riapertura
        } else {
            vlc.configure(url: url, startSeconds: start, live: live)
            vlc.play()
        }
        if live, index < channels.count {
            UserDefaults.standard.set(channels[index].streamId, forKey: "lastLiveChannel")
        }
        registerRemote()
        if live, index < channels.count { commitChannel(index) }
        startTicker()
        showControls = true
        scheduleHide()
    }

    /// Con una sola connessione un download in corso la occuperebbe: il server
    /// rifiuterebbe (403) il flusso finché il download non finisce. Si mette in pausa
    /// (conservando i dati di ripresa: si riprende a mano da Download).
    private func pauseDownloadsIfSingleConnection() {
        guard singleConnection, !url.isFileURL, !continuingFromMini else { return }
        let dm = DownloadManager.shared
        let running = dm.items.filter { $0.state == .downloading }
        guard !running.isEmpty else { return }
        for it in running { dm.pause(id: it.id) }
        showToast("Download in pausa: l'abbonamento ammette una sola connessione")
    }

    /// La TV (Chromecast) ha smesso di trasmettere a pannello chiuso (errore, Ferma dal
    /// telecomando della TV, TV spenta): si riprende con VLC sull'iPhone.
    private func resumeAfterCastIfNeeded() {
        guard castTookOver, chromecast == nil, !CastManager.shared.isCasting, vlc.onEnded != nil else { return }
        castTookOver = false
        let p = CastManager.shared.position
        vlc.retryNow(at: live ? nil : (p > 5 ? p : nil))
        registerRemote()
        if let e = CastManager.shared.errorText {
            showToast(e)
            CastManager.shared.errorText = nil
        }
    }

    private func teardown() {
        // >>> onda5-player
        autoSubs.cancel()
        // Il lettore può tornare al multischermo: lì il video deve vedersi.
        // Con "Riduci" invece il "Solo audio" resta acceso anche nel mini-lettore.
        if vlc.audioOnly && miniHandOff == nil { vlc.setAudioOnly(false) }
        // <<< onda5-player
        finishRecording(notify: false)
        hideTask?.cancel(); zapTask?.cancel(); toastTask?.cancel(); hudTask?.cancel()
        nextTask?.cancel(); tickTask?.cancel(); archiveTask?.cancel()
        sleepTimer = nil; sleepChoice = nil      // il timer di spegnimento vale solo per questo player
        // onda5-system (merge): con "Riduci" la diretta continua nel mini → la Live Activity resta.
        if miniHandOff != nil { LiveActivityManager.shared.keepThroughHandOff() }
        NowPlayingService.shared.deactivate()
        PlayerRemote.shared.detach()             // niente più comandi dal Watch verso questo player
        // Il canale non è più a schermo intero: una richiesta dello stesso canale (Watch,
        // widget, promemoria) deve di nuovo aprire il player (dal mini lo riprende senza riaprire).
        if live, let p = playingIndex, p < channels.count,
           app.playingLiveStreamID == channels[p].streamId { app.playingLiveStreamID = nil }
        saveSystemPlayerResume()
        if !live, didBegin, let k = currentResumeKey {
            // Se è arrivato in fondo la ripresa è già stata azzerata (a meno che sia ripartito).
            // Con AirPlay/PiP VLC è fermo: vale il punto appena salvato dal lettore di sistema.
            if !inSystemPlayer, !currentEnded || vlc.playing {
                let s = vlc.currentSeconds
                if s > 5 { app.setResume(k, seconds: s, duration: vlc.durationSeconds) }
            }
            app.commitResume()
        }
        // Le chiusure catturano la vista: staccale per non tenere vivo il controller.
        vlc.onTick = nil
        vlc.onEnded = nil
        vlc.onRecordingStopped = nil
        vlc.onTimeshiftLost = nil
        // >>> onda5-mini
        if let m = miniHandOff, m.controller === vlc, MiniPlayerCenter.shared.adopt(m, app: app) {
            vlc.restoreVolume()      // "Riduci": continua nel mini-lettore
        } else
        // <<< onda5-mini
        if let back = onHandBack, back(vlc) {
            vlc.restoreVolume()      // lo riprende il multischermo: niente stop, niente riapertura
        } else {
            vlc.stop()
            vlc.restoreVolume()
            LiveActivityManager.shared.end()     // onda5-system (merge): "Riduci" non riuscito → via l'attività
        }
        screenWakeReleased = true
        ScreenWake.keepAwake(false, by: screenWakeKey)
        DownloadManager.shared.endPlayback(screenWakeKey)   // il mini/multischermo tiene la sua
        if landscape { OrientationLock.set(.portrait) }
        OrientationLock.unlock()
    }

    // >>> onda5-mini
    // MARK: - mini-lettore ("Riduci")

    /// "Riduci" possibile: VLC sta suonando qui (non AirPlay/PiP/Chromecast), niente
    /// registrazione (legata a questa vista), niente archivio (stato della vista),
    /// non nel multischermo (il lettore torna al riquadro).
    private var canMinimize: Bool {
        onHandBack == nil && didBegin && !vpnGate && !inSystemPlayer
            && !castTookOver && !CastManager.shared.isCasting
            && !vlc.recording && recStart == nil && recSession == nil
            && archiveStart == nil && archiveTask == nil && !sleepFading
            && nextCountdown == nil && !currentEnded      // onda5-fix: contenuto finito
    }

    /// Chiude lo schermo intero senza fermare: il lettore passa al mini-lettore.
    private func minimize() {
        guard canMinimize else { return }
        zapTask?.cancel(); zapTask = nil
        cancelNextEpisode()
        let i = live ? (playingIndex ?? index) : index
        let t = (live && i < channels.count) ? channels[i].name : currentTitle
        // onda5-fix: "fine programma"/"fine film" seguono la riproduzione anche nel mini.
        var follows = false
        if case .programEnd? = sleepTimer { follows = true }
        if case .contentEnd? = sleepTimer { follows = true }
        miniHandOff = MiniPlayerSession(
            controller: vlc, url: vlc.sourceURL ?? url, title: t, live: live,
            resumeKey: currentResumeKey,
            channels: channels, channelIndex: i,
            episodes: episodes, episodeIndex: epIndex,
            sleepDeadline: sleepDeadline,
            sleepFollowsPlayback: follows,
            skin: skin)
        dismiss()
    }
    // <<< onda5-mini
    // >>> onda5-player
    // MARK: - tastierino, solo audio, sottotitoli online

    /// Tastierino: numero del canale (o posizione nella lista) → stesso zapping di swipe/pulsanti.
    private func goToChannelNumber(_ n: Int) {
        guard canZap else { return }
        guard let i = ChannelKeypad.index(for: n, in: channels) else {
            showToast("Canale \(n) non trovato")
            return
        }
        if i == index {
            showToast("\(ChannelKeypad.displayNumber(of: channels[i], position: i)) · \(channels[i].name)")
            return
        }
        zap(i - index)
    }

    private func toggleAudioOnly() {
        if !vlc.audioOnly && vlc.recording {
            showToast("Non disponibile durante la registrazione")
            return
        }
        vlc.setAudioOnly(!vlc.audioOnly)
        showToast(vlc.audioOnly ? "Solo audio: video spento, risparmi batteria" : "Video riattivato")
        scheduleHide()
    }

    /// Cosa si sta guardando, per OpenSubtitles.
    private var subtitleRequest: OnlineSubtitleRequest {
        OnlineSubtitleRequest(resumeKey: currentResumeKey, title: currentTitle, client: app.client)
    }
    // <<< onda5-player

    private func toggleControls() {
        if showChannelList { showChannelList = false; return }
        skinHold = false
        showControls.toggle()
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled && !isScrubbing && !showChannelList && !skinHold { showControls = false }
        }
    }
}

// MARK: - Scelta tracce audio / sottotitoli / formato

struct TrackSelectionSheet: View {
    @ObservedObject var vlc: VLCController
    var online: OnlineSubtitleRequest? = nil      // onda5-player: "Cerca online…"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Audio") {
                    if vlc.audioTracks.isEmpty {
                        Text("Nessuna traccia disponibile").foregroundStyle(.secondary)
                    }
                    ForEach(vlc.audioTracks) { t in
                        row(t.name, t.id == vlc.currentAudioIndex) { vlc.setAudioTrack(t.id) }
                    }
                }
                Section("Sottotitoli") {
                    if vlc.subtitleTracks.isEmpty {
                        Text("Nessun sottotitolo in questo flusso").foregroundStyle(.secondary)
                    }
                    // La lista di VLC comprende già "Disattiva" (indice -1).
                    ForEach(vlc.subtitleTracks) { t in
                        row(t.name, t.id == vlc.currentSubtitleIndex) { vlc.setSubtitle(t.id) }
                    }
                    // >>> onda5-player
                    if let online {
                        NavigationLink {
                            OnlineSubtitlesView(vlc: vlc, request: online)
                        } label: {
                            Label("Cerca online…", systemImage: "magnifyingglass")
                        }
                    }
                    // <<< onda5-player
                }
                Section("Formato video") {
                    ForEach(VideoFit.allCases, id: \.self) { f in
                        row(f.label, f == vlc.fit) { vlc.applyVideoFit(f) }
                    }
                }
            }
            .navigationTitle("Audio e video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
        }
        .onAppear { vlc.refreshTracks() }
        .presentationDetents([.medium, .large])
    }

    private func row(_ name: String, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
    }
}

// MARK: - Velocità e sincronia

struct PlaybackTuningSheet: View {
    @ObservedObject var vlc: VLCController
    let live: Bool
    @Environment(\.dismiss) private var dismiss

    private let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        NavigationStack {
            List {
                if !live {
                    Section("Velocità") {
                        ForEach(speeds, id: \.self) { r in
                            row(Self.speedLabel(r), r == vlc.rate) { vlc.setRate(r) }
                        }
                    }
                }
                Section {
                    delayRow(vlc.audioDelayMs, step: 50) { vlc.setAudioDelay(ms: $0) }
                } header: {
                    Text("Ritardo audio")
                } footer: {
                    Text("Se le voci arrivano prima del movimento delle labbra, aumenta il ritardo (+).")
                }
                Section {
                    delayRow(vlc.subtitleDelayMs, step: 100) { vlc.setSubtitleDelay(ms: $0) }
                } header: {
                    Text("Ritardo sottotitoli")
                } footer: {
                    Text("Se i sottotitoli compaiono troppo presto, aumenta il ritardo (+).")
                }
                Section {
                    ForEach(SubtitleSize.allCases) { size in
                        row(size.label, size == vlc.subtitleSize) { vlc.setSubtitleSize(size) }
                    }
                } header: {
                    Text("Dimensione sottotitoli")
                } footer: {
                    Text("Cambiando dimensione il video riparte dallo stesso punto.")
                }
            }
            .navigationTitle("Velocità e sincronia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func delayRow(_ value: Int, step: Int, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 14) {
            Button { set(value - step) } label: {
                Image(systemName: "minus.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Meno \(step) millisecondi")
            Text(Self.delayLabel(value))
                .font(.body.monospacedDigit())
                .frame(minWidth: 86)
            Button { set(value + step) } label: {
                Image(systemName: "plus.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Più \(step) millisecondi")
            Spacer(minLength: 8)
            Button("Azzera") { set(0) }
                .buttonStyle(.borderless)
                .disabled(value == 0)
        }
    }

    private func row(_ name: String, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
    }

    /// 1 -> "Normale", 1.25 -> "1,25×".
    static func speedLabel(_ r: Float) -> String {
        if r == 1 { return "Normale" }
        var s = String(format: "%.2f", Double(r))
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s.replacingOccurrences(of: ".", with: ",") + "×"
    }

    /// 0 -> "0 ms", 150 -> "+0,15 s", -50 -> "−0,05 s".
    static func delayLabel(_ ms: Int) -> String {
        if ms == 0 { return "0 ms" }
        let s = String(format: "%.2f s", Double(abs(ms)) / 1000).replacingOccurrences(of: ".", with: ",")
        return (ms > 0 ? "+" : "−") + s
    }
}

// MARK: - Volume di sistema e orientamento

/// Lo slider nascosto di MPVolumeView è l'unico modo pubblico per cambiare il
/// volume di sistema dall'app (ed evita l'HUD di iOS sopra il video).
enum SystemVolume {
    static weak var slider: UISlider?
    static var current: Float { slider?.value ?? AVAudioSession.sharedInstance().outputVolume }
    static func set(_ v: Float) { slider?.setValue(v, animated: false) }
}

struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        SystemVolume.slider = v.subviews.compactMap { $0 as? UISlider }.first
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if SystemVolume.slider == nil {
            SystemVolume.slider = uiView.subviews.compactMap { $0 as? UISlider }.first
        }
    }
}

/// Ruota l'interfaccia anche col blocco rotazione attivo (pulsante nel player).
/// L'AppDelegate restituisce `mask` come orientamenti consentiti.
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown
    /// Orientamenti fuori dal lettore: solo verticale mentre è aperta una piattaforma.
    private static var free: UIInterfaceOrientationMask = .allButUpsideDown
    /// Cresce a ogni `set`: uno sblocco in attesa non deve raddrizzare un lettore riaperto subito dopo.
    private static var turn = 0

    static func portraitOnly(_ on: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        free = on ? .portrait : .allButUpsideDown
        if on { set(.portrait) } else { unlock() }
    }

    static func set(_ m: UIInterfaceOrientationMask) {
        mask = m
        turn += 1
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: m)) { _ in }
    }

    /// Torna alla rotazione libera (dopo aver chiuso il player).
    static func unlock() {
        let asked = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard asked == turn else { return }
            mask = free
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return }
            for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        }
    }
}

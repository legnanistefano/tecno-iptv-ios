import SwiftUI
import AVFoundation
import MediaPlayer
import XtreamKit

/// Apertura del player in diretta: lista su cui fare zapping + canale di partenza.
struct LiveLaunch: Identifiable {
    let id = UUID()
    let url: URL
    let channels: [XtreamLiveStream]
    let index: Int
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
/// - Sempre: tracce audio/sottotitoli, formato video (Adatta/Riempi/16:9/4:3/1:1),
///   velocità e sincronia, info flusso, luminosità (scorri a sinistra) e volume
///   (scorri a destra), rotazione, comandi sulla schermata di blocco, controllo VPN.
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
    @StateObject private var vlc = VLCController()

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

    // Chromecast (pannello CastPickerSheet)
    @State private var chromecast: ChromecastLaunch?
    @State private var castTookOver = false   // la TV ha preso il posto di VLC (resta vero anche chiudendo il pannello)

    private struct AirPlayLaunch: Equatable { let url: URL; let start: Double }

    private enum DragAxis { case horizontal, brightness, volume }
    private struct HUD: Equatable { let icon: String; let value: Float }

    private var canZap: Bool { live && channels.count > 1 }
    private var hasNextEpisode: Bool { !live && epIndex + 1 < episodes.count }
    private var canGoBack: Bool {
        guard canZap, let p = previousIndex else { return false }
        return p < channels.count
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                VLCVideoSurface(controller: vlc).ignoresSafeArea()
                // Necessaria per regolare il volume di sistema col gesto (e nasconde l'HUD di iOS).
                SystemVolumeView().frame(width: 1, height: 1).opacity(0.01)

                gestureLayer(geo)
                statusOverlay

                if let hud { hudView(hud) }
                if seekFlash != 0 { seekFlashView(geo) }
                if let toast { toastView(toast) }
                if showInfo, let info { infoPanel(info) }
                if let start = recStart { recBadge(start) }

                if showControls {
                    controls(geo).transition(.opacity)
                }
                if let n = nextCountdown, hasNextEpisode {
                    nextEpisodeCard(n, geo).transition(.opacity).zIndex(5)
                }
                if showChannelList && canZap {
                    channelPanel(geo).transition(.move(edge: .trailing))
                }
                if let a = airPlay {
                    AirPlayPlayerView(url: a.url, title: currentTitle, startSeconds: a.start) { secs in
                        airPlay = nil
                        // Torna al lettore VLC sull'iPhone: in diretta sul canale mostrato,
                        // nei film dal punto raggiunto (o da prima, se AirPlay non è partito).
                        if live, index < channels.count, let u = app.client?.playbackURL(live: channels[index]) {
                            vlc.switchTo(url: u, live: true)
                            UserDefaults.standard.set(channels[index].streamId, forKey: "lastLiveChannel")
                            commitChannel(index)
                        } else {
                            vlc.retryNow(at: live ? nil : (secs > 5 ? secs : a.start))
                        }
                        // AVPlayerViewController ha lasciato "In riproduzione": torna a VLC.
                        registerRemote()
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
                            if vpnGateNext { vpnGateNext = false } else { dismiss() }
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
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.25), value: showChannelList)
        .animation(.easeInOut(duration: 0.2), value: nextCountdown == nil)
        .sheet(isPresented: $showTracks) { TrackSelectionSheet(vlc: vlc) }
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
        .onChange(of: vlc.playing) { _ in updateNowPlaying() }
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

    @ViewBuilder private var statusOverlay: some View {
        if vlc.failed {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle).foregroundStyle(.orange)
                Text("Impossibile riprodurre questo flusso.")
                    .font(.headline)
                if live {
                    Text("Se succede con tanti canali, cambia formato (HLS / MPEG-TS) in Impostazioni.")
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                HStack(spacing: 12) {
                    Button { vlc.retryNow() } label: { Label("Riprova", systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent)
                    if canZap {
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
                    Text("Riconnessione…").font(.subheadline).foregroundStyle(.white.opacity(0.85))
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
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.white)
        .padding(10)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 300, alignment: .leading)
        .padding(.top, 56)
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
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

            VStack(alignment: .leading, spacing: 2) {
                Text(currentTitle).font(.headline).lineLimit(1)
                if let p = nowOnAir {
                    Text("Ora: \(p.title) · \(Fmt.clock(p.start))–\(Fmt.clock(p.stop))")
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
                Button {
                    // Stesse regole di AirPlay: canale Xtream in HLS, altrimenti il flusso in riproduzione.
                    let src = (live && index < channels.count) ? app.client?.castURL(live: channels[index]) : vlc.sourceURL
                    chromecast = ChromecastLaunch(url: src ?? vlc.sourceURL ?? url, start: live ? 0 : vlc.currentSeconds)
                } label: {
                    Label("Trasmetti a Chromecast", systemImage: "tv.and.mediabox")
                }
                Button { toggleInfo() } label: {
                    if showInfo {
                        Label("Nascondi info flusso", systemImage: "info.circle.fill")
                    } else {
                        Label("Info flusso", systemImage: "info.circle")
                    }
                }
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
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("DIRETTA").font(.caption2).bold()
                Spacer()
                if canZap {
                    Text("Scorri ← → per cambiare canale")
                        .font(.caption2).foregroundStyle(.white.opacity(0.6))
                }
            }
            .foregroundStyle(.white)
            .allowsHitTesting(false)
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

    // MARK: - lista canali laterale

    private func channelPanel(_ geo: GeometryProxy) -> some View {
        HStack(spacing: 0) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { showChannelList = false }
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
    private var nowOnAir: EPGProgram? {
        guard live, index < channels.count else { return nil }
        return app.epg.current(for: channels[index].epgChannelId)
    }

    /// Passa al lettore di sistema per AirPlay (TV, o schermo dell'auto da fermi).
    private func startAirPlay() {
        let src: URL?
        if live, index < channels.count {
            // Canale Xtream: versione HLS; canale M3U: il suo indirizzo diretto (se HLS/MP4).
            src = app.client?.castURL(live: channels[index]).flatMap { AirPlayPlayerView.compatibleURL($0) }
        } else {
            src = vlc.sourceURL.flatMap { AirPlayPlayerView.compatibleURL($0) }
        }
        guard let u = src else {
            showToast(live ? "Questo canale non si può trasmettere: solo sull'iPhone"
                           : "MKV/AVI non si possono trasmettere: solo sull'iPhone")
            return
        }
        let pos = live ? 0 : vlc.currentSeconds
        finishRecording()
        cancelNextEpisode()
        zapTask?.cancel(); zapTask = nil      // uno zapping in sospeso riaprirebbe VLC dietro AirPlay
        vlc.stop()
        showControls = false
        // AVPlayerViewController pubblica da sé "In riproduzione": il servizio si fa da parte.
        NowPlayingService.shared.deactivate()
        airPlay = AirPlayLaunch(url: u, start: pos)
    }

    private func zap(_ delta: Int) {
        guard canZap, delta != 0 else { return }
        finishRecording()
        let n = channels.count
        index = ((index + delta) % n + n) % n
        let target = index
        let ch = channels[target]
        currentTitle = ch.name
        showToast("\(target + 1) · \(ch.name)")
        // Breve attesa: premendo più volte di fila si salta ai canali successivi
        // senza aprire ogni flusso intermedio.
        zapTask?.cancel()
        zapTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let u = app.client?.playbackURL(live: ch) else { return }
            vlc.switchTo(url: u, live: true)
            UserDefaults.standard.set(ch.streamId, forKey: "lastLiveChannel")
            commitChannel(target)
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
        app.noteRecentChannel(channels[i].streamId)
        updateNowPlaying()
    }

    // MARK: - episodio successivo

    /// Fine vera del contenuto on-demand (segnalata da VLC).
    private func handleEnded() {
        guard !live, didBegin else { return }
        // Visto fino in fondo: niente ripresa a fine titoli la prossima volta.
        if let k = currentResumeKey, vlc.durationSeconds > 0 {
            app.setResume(k, seconds: 0, duration: vlc.durationSeconds)
            app.commitResume()
            currentEnded = true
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
        guard hasNextEpisode, !vpnGate else { return }
        cancelNextEpisode()
        // Controllo VPN anche qui: l'episodio successivo può essere in streaming
        // anche se quello attuale era un file scaricato (o la VPN si è spenta nel frattempo).
        if !skipVPN {
            let vpn = VPNMonitor.shared
            if vpn.needsGate(for: episodes[epIndex + 1].url) && (vpn.mode == .block || !vpnWarned) {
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
        epIndex += 1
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

    /// Aggiornamenti periodici: info flusso e "In riproduzione".
    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                if showInfo { info = vlc.streamInfo() }
                updateNowPlaying()
            }
        }
    }

    /// Comandi della schermata di blocco / Centro di Controllo / cuffie.
    private func registerRemote() {
        guard didBegin, airPlay == nil else { return }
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
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        guard didBegin, airPlay == nil, NowPlayingService.shared.isActive else { return }
        let logo: String? = (live && index < channels.count) ? channels[index].icon : nil
        let subtitle: String? = live ? (nowOnAir?.title ?? "Diretta") : nil
        NowPlayingService.shared.update(
            title: currentTitle, subtitle: subtitle, live: live,
            elapsed: vlc.currentSeconds, duration: vlc.durationSeconds,
            playing: vlc.playing, rate: vlc.rate, artworkURL: logo)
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
        index = channels.isEmpty ? 0 : min(max(channelIndex, 0), channels.count - 1)
        epIndex = episodes.isEmpty ? 0 : min(max(episodeIndex, 0), episodes.count - 1)
        currentTitle = title
        setResumeKey(resumeKey)
        UIApplication.shared.isIdleTimerDisabled = true      // lo schermo non si spegne durante la visione
        VLCController.activateAudioSession()
        let a = app, lv = live, ctl = vlc
        // La chiave si legge dal controller a ogni avanzamento: cambia con l'episodio successivo.
        vlc.onTick = { [weak ctl] secs, dur in
            guard !lv, let k = ctl?.resumeKey else { return }
            Task { @MainActor in a.setResume(k, seconds: secs, duration: dur) }
        }
        vlc.onEnded = { Task { @MainActor in handleEnded() } }
        vlc.onRecordingStopped = { path in Task { @MainActor in recordingInterrupted(path) } }

        // Controllo VPN prima di aprire un flusso di rete (i file locali non passano di qui).
        let vpn = VPNMonitor.shared
        vpn.refresh()
        if vpn.needsGate(for: url) {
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
        vlc.configure(url: url, startSeconds: start, live: live)
        vlc.play()
        if live, index < channels.count {
            UserDefaults.standard.set(channels[index].streamId, forKey: "lastLiveChannel")
        }
        registerRemote()
        if live, index < channels.count { commitChannel(index) }
        startTicker()
        showControls = true
        scheduleHide()
    }

    private func teardown() {
        finishRecording(notify: false)
        hideTask?.cancel(); zapTask?.cancel(); toastTask?.cancel(); hudTask?.cancel()
        nextTask?.cancel(); tickTask?.cancel()
        NowPlayingService.shared.deactivate()
        if !live, didBegin, let k = currentResumeKey {
            // Se è arrivato in fondo la ripresa è già stata azzerata (a meno che sia ripartito).
            if !currentEnded || vlc.playing {
                let s = vlc.currentSeconds
                if s > 5 { app.setResume(k, seconds: s, duration: vlc.durationSeconds) }
            }
            app.commitResume()
        }
        // Le chiusure catturano la vista: staccale per non tenere vivo il controller.
        vlc.onTick = nil
        vlc.onEnded = nil
        vlc.onRecordingStopped = nil
        vlc.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        if landscape { OrientationLock.set(.portrait) }
        OrientationLock.unlock()
    }

    private func toggleControls() {
        if showChannelList { showChannelList = false; return }
        showControls.toggle()
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled && !isScrubbing && !showChannelList { showControls = false }
        }
    }
}

// MARK: - Scelta tracce audio / sottotitoli / formato

struct TrackSelectionSheet: View {
    @ObservedObject var vlc: VLCController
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

    static func set(_ m: UIInterfaceOrientationMask) {
        mask = m
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: m)) { _ in }
    }

    /// Torna alla rotazione libera (dopo aver chiuso il player).
    static func unlock() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            mask = .allButUpsideDown
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return }
            for w in scene.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        }
    }
}

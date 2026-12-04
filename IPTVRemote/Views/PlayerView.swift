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

/// Player a schermo intero basato su VLC (vedi VLCPlayerView.swift).
///
/// - Diretta: cambio canale con ◀︎ ▶︎, scorrendo a destra/sinistra o dalla lista
///   laterale; riconnessione automatica se il flusso cade.
/// - On-demand (`resumeKey`): barra di avanzamento, ±10 s con doppio tocco ai lati,
///   salvataggio e ripresa della posizione.
/// - Sempre: tracce audio/sottotitoli, formato video (Adatta/Riempi/16:9/4:3/1:1),
///   luminosità (scorri a sinistra) e volume (scorri a destra), rotazione.
struct PlayerView: View {
    let url: URL
    let title: String
    let live: Bool
    var resumeKey: String? = nil
    var channels: [XtreamLiveStream] = []
    var channelIndex: Int = 0

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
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

    private struct AirPlayLaunch: Equatable { let url: URL; let start: Double }

    private enum DragAxis { case horizontal, brightness, volume }
    private struct HUD: Equatable { let icon: String; let value: Float }

    private var canZap: Bool { live && channels.count > 1 }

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

                if showControls {
                    controls(geo).transition(.opacity)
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
                        } else {
                            vlc.retryNow(at: live ? nil : (secs > 5 ? secs : a.start))
                        }
                    }
                    .transition(.opacity)
                    .zIndex(10)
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
        .sheet(isPresented: $showTracks) { TrackSelectionSheet(vlc: vlc) }
        .onAppear { startPlayback() }
        .onDisappear { teardown() }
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
            roundButton("airplayvideo", label: "Trasmetti su TV o auto") { startAirPlay() }
            roundButton(landscape ? "iphone" : "iphone.landscape", label: "Ruota") { rotate() }
            Menu {
                Button { showTracks = true } label: {
                    Label("Audio e sottotitoli", systemImage: "captions.bubble")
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

    private var transport: some View {
        HStack(spacing: 44) {
            if live {
                if canZap {
                    Button { zap(-1) } label: { Image(systemName: "backward.end.fill") }
                        .accessibilityLabel("Canale precedente")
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
            src = app.client?.liveURL(streamId: channels[index].streamId, format: .m3u8)
        } else {
            src = vlc.sourceURL.flatMap { AirPlayPlayerView.compatibleURL($0) }
        }
        guard let u = src else {
            showToast("MKV/AVI non si possono trasmettere: solo sull'iPhone")
            return
        }
        let pos = live ? 0 : vlc.currentSeconds
        zapTask?.cancel(); zapTask = nil      // uno zapping in sospeso riaprirebbe VLC dietro AirPlay
        vlc.stop()
        showControls = false
        airPlay = AirPlayLaunch(url: u, start: pos)
    }

    private func zap(_ delta: Int) {
        guard canZap, delta != 0 else { return }
        let n = channels.count
        index = ((index + delta) % n + n) % n
        let ch = channels[index]
        currentTitle = ch.name
        showToast("\(index + 1) · \(ch.name)")
        // Breve attesa: premendo più volte di fila si salta ai canali successivi
        // senza aprire ogni flusso intermedio.
        zapTask?.cancel()
        zapTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let u = app.client?.playbackURL(live: ch) else { return }
            vlc.switchTo(url: u, live: true)
            UserDefaults.standard.set(ch.streamId, forKey: "lastLiveChannel")
        }
        scheduleHide()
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
        currentTitle = title
        UIApplication.shared.isIdleTimerDisabled = true      // lo schermo non si spegne durante la visione
        VLCController.activateAudioSession()
        let a = app, lv = live, rk = resumeKey
        let start = (!lv && rk != nil) ? app.resumePosition(rk!) : 0
        vlc.onTick = { secs, dur in
            guard !lv, let k = rk else { return }
            Task { @MainActor in a.setResume(k, seconds: secs, duration: dur) }
        }
        vlc.configure(url: url, startSeconds: start, live: live)
        vlc.play()
        if live, index < channels.count {
            UserDefaults.standard.set(channels[index].streamId, forKey: "lastLiveChannel")
        }
        scheduleHide()
    }

    private func teardown() {
        hideTask?.cancel(); zapTask?.cancel(); toastTask?.cancel(); hudTask?.cancel()
        if !live, let k = resumeKey {
            let s = vlc.currentSeconds
            if s > 5 { app.setResume(k, seconds: s, duration: vlc.durationSeconds) }
            app.commitResume()
        }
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

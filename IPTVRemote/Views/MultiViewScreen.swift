import SwiftUI
import XtreamKit

/// Multischermo: 2 (affiancati) o 4 (griglia 2×2) dirette insieme, ognuna col suo
/// lettore VLC. Solo il riquadro selezionato ha l'audio.
///
/// - Tocco su un riquadro: lo seleziona (bordo colorato + audio).
/// - Doppio tocco: apre quel canale a schermo intero (i lettori del multischermo si fermano
///   e ripartono al ritorno).
/// - Tieni premuto (o "Cambia canale"): scelta del canale con ricerca, preferiti in cima.
/// - Sempre in orizzontale, schermo sempre acceso; controllo VPN prima di partire.
struct MultiViewScreen: View {
    /// Tutti i canali visibili (scelta del canale, zapping a schermo intero).
    let channels: [XtreamLiveStream]
    /// Lista mostrata adesso in Live TV (categoria scelta): riempie i riquadri
    /// dopo recenti e preferiti.
    var categoryChannels: [XtreamLiveStream] = []

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = MultiViewModel()
    @AppStorage("multiViewLayout") private var savedLayout = MultiViewLayout.quad.rawValue

    @State private var started = false
    @State private var closing = false
    @State private var tornDown = false
    @State private var vpnGate = false
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var pickerTile: MultiViewTile?
    @State private var fullScreen: LiveLaunch?
    /// Riquadro aperto a schermo intero (al ritorno segue l'eventuale cambio canale).
    @State private var fullTileID: UUID?
    @State private var fullOpen = false
    /// Lo schermo intero è stato chiuso per sempre (timer di spegnimento, Stop dal Watch):
    /// al ritorno si chiude anche il multischermo invece di far ripartire i riquadri.
    @State private var closeAfterFullScreen = false
    /// Apertura dello schermo intero in attesa che i flussi dei riquadri si chiudano.
    @State private var fullOpenTask: Task<Void, Never>?
    /// L'interfaccia era già orizzontale all'apertura: alla chiusura non forzare il verticale.
    @State private var wasLandscape = false
    /// Istruzioni per vedere il multischermo sulla TV (duplicazione dello schermo).
    @State private var showTVHelp = false
    /// Avviso (una volta sola) per gli abbonamenti con una sola connessione.
    @State private var showSingleNotice = false
    /// Chiave del multischermo in ScreenWake (blocco automatico dello schermo).
    @State private var screenWakeKey = "multiview-" + UUID().uuidString

    var body: some View {
        GeometryReader { outer in
            let insets = outer.safeAreaInsets
            ZStack {
                Color.black.ignoresSafeArea()

                if model.tiles.isEmpty {
                    emptyView
                } else {
                    GeometryReader { full in
                        grid(size: full.size, insets: insets)
                    }
                    .ignoresSafeArea()
                }

                if showControls && !vpnGate && !model.tiles.isEmpty {
                    controlBar(insets: insets)
                        .transition(.opacity)
                }

                if vpnGate {
                    VPNGateView(
                        blocking: VPNMonitor.shared.mode == .block,
                        onContinue: { beginPlayback() },
                        onCancel: { close() }
                    )
                    .transition(.opacity)
                    .zIndex(20)
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.25), value: model.layout)
        .onAppear { setup() }
        .onDisappear {
            // Anche lo schermo intero su un canale fa "sparire" questa vista: lì non chiudere.
            if !fullOpen { teardown() }
        }
        // Tocco su un promemoria: chiudi il multischermo, Live TV apre il canale richiesto.
        .onReceive(app.$pendingLiveStreamID) { id in if id != nil { close() } }
        .onChange(of: scenePhase) { phase in
            guard !fullOpen else { return }
            switch phase {
            case .background: model.enterBackground()
            case .active: model.enterForeground()
            default: break
            }
        }
        .sheet(isPresented: $showTVHelp) { MultiViewTVHelp() }
        .alert("Un riquadro alla volta", isPresented: $showSingleNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Ora è dal vivo solo il riquadro selezionato: tocca un riquadro per passare a quel canale (il server impiega qualche secondo a liberare la connessione). Usalo se alcuni riquadri restano su «Riconnessione…». Tocca di nuovo il pulsante per tornare a tutti i riquadri dal vivo.")
        }
        .sheet(item: $pickerTile) { tile in
            MultiViewChannelPicker(
                channels: channels,
                onScreen: Set(model.tiles.filter { $0 !== tile }.map { $0.channel.streamId }),
                current: tile.channel.streamId
            ) { ch in
                app.noteRecentChannel(ch.streamId)
                model.setChannel(ch, for: tile)
                model.select(tile)
            }
            .environmentObject(app)
        }
        .fullScreenCover(item: $fullScreen, onDismiss: returnFromFullScreen) { l in
            PlayerView(url: l.url, title: l.channels[l.index].name, live: true,
                       channels: l.channels, channelIndex: l.index,
                       adoptedPlayer: l.player,
                       // onda5-fix: chiusura sempre presente, così "Riduci" non compare dal multischermo.
                       onHandBack: { c in l.player != nil && model.acceptsReturn(of: c) },
                       onFinalClose: { closeAfterFullScreen = true })
                .environmentObject(app)
        }
    }

    // MARK: - griglia

    private func grid(size: CGSize, insets: EdgeInsets) -> some View {
        let tiles = model.tiles
        let frames = Self.tileFrames(count: tiles.count, in: size)
        return ZStack(alignment: .topLeading) {
            // Una sola struttura per 2 e 4 riquadri: cambiando disposizione i riquadri
            // esistenti mantengono la loro superficie video (VLC non la cambia al volo).
            ForEach(Array(tiles.enumerated()), id: \.element.id) { i, tile in
                let f = i < frames.count ? frames[i] : .zero
                MultiViewTileView(
                    tile: tile,
                    selected: tile.id == model.selectedID,
                    // Una sola connessione: i riquadri non selezionati sono fermi.
                    idle: model.singleConnection && tile.id != model.selectedID,
                    singleConnection: model.singleConnection,
                    insets: Self.overlayInsets(for: f, in: size, safe: insets),
                    onTap: {
                        model.select(tile)
                        revealControls()
                    },
                    onDoubleTap: { openFullScreen(tile) },
                    onLongPress: { openPicker(tile) },
                    onRetry: { model.retry(tile) }
                )
                .frame(width: max(f.width, 0), height: max(f.height, 0))
                .position(x: f.midX, y: f.midY)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Posizione dei riquadri: 1 = tutto, 2 = affiancati (uno sopra l'altro se verticale),
    /// 3-4 = griglia 2×2.
    static func tileFrames(count: Int, in size: CGSize) -> [CGRect] {
        let gap: CGFloat = 2
        let w = size.width, h = size.height
        switch count {
        case 0:
            return []
        case 1:
            return [CGRect(x: 0, y: 0, width: w, height: h)]
        case 2:
            if w >= h {
                let tw = (w - gap) / 2
                return [CGRect(x: 0, y: 0, width: tw, height: h),
                        CGRect(x: tw + gap, y: 0, width: tw, height: h)]
            } else {
                let th = (h - gap) / 2
                return [CGRect(x: 0, y: 0, width: w, height: th),
                        CGRect(x: 0, y: th + gap, width: w, height: th)]
            }
        default:
            let tw = (w - gap) / 2, th = (h - gap) / 2
            var out: [CGRect] = []
            for i in 0..<count {
                let col = CGFloat(i % 2), row = CGFloat((i / 2) % 2)
                out.append(CGRect(x: col * (tw + gap), y: row * (th + gap), width: tw, height: th))
            }
            return out
        }
    }

    /// Margini per le scritte del riquadro: sui lati che toccano il bordo dello schermo
    /// evita Dynamic Island e angoli arrotondati.
    static func overlayInsets(for f: CGRect, in size: CGSize, safe: EdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: f.minY < 1 ? safe.top : 0,
            leading: f.minX < 1 ? safe.leading : 0,
            bottom: f.maxY > size.height - 1 ? safe.bottom : 0,
            trailing: f.maxX > size.width - 1 ? safe.trailing : 0
        )
    }

    // MARK: - comandi

    private func controlBar(insets: EdgeInsets) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                barButton("xmark", label: "Chiudi multischermo") { close() }

                Divider().frame(height: 22).overlay(Color.white.opacity(0.25))

                ForEach(MultiViewLayout.allCases) { l in
                    Button {
                        savedLayout = l.rawValue
                        model.setLayout(l)
                        revealControls()
                    } label: {
                        Image(systemName: l.icon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(model.layout == l ? Color.black : Color.white)
                            .frame(width: 40, height: 34)
                            .background(model.layout == l ? Color.white : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(l.label)
                    .accessibilityAddTraits(model.layout == l ? .isSelected : [])
                }

                Divider().frame(height: 22).overlay(Color.white.opacity(0.25))

                Button {
                    if let t = model.selectedTile { openPicker(t) }
                } label: {
                    Label("Cambia canale", systemImage: "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .contentShape(Rectangle())
                }
                barButton("arrow.up.left.and.arrow.down.right", label: "Schermo intero") {
                    if let t = model.selectedTile { openFullScreen(t) }
                }
                barButton(model.singleConnection ? "1.square.fill" : "1.square",
                          label: model.singleConnection ? "Tutti i riquadri dal vivo" : "Un riquadro alla volta") {
                    let on = !model.singleConnection
                    model.setOneAtATime(on)
                    if on { showSingleNotice = true }
                    revealControls()
                }
                barButton("tv", label: "Guarda sulla TV") { showTVHelp = true }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))

            Text("Tocca: audio · Doppio tocco: schermo intero · Tieni premuto: cambia canale")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.55), in: Capsule())
        }
        .padding(.top, max(insets.top, 8))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func barButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.split.2x2")
                .font(.system(size: 44))
                .foregroundStyle(.white.opacity(0.6))
            Text("Nessun canale disponibile per il multischermo.")
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            Button("Chiudi") { close() }
                .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }

    // MARK: - ciclo di vita

    private func setup() {
        guard !started else { return }
        started = true
        MiniPlayerCenter.shared.stop()      // onda5-mini: un flusso alla volta, il mini-lettore si ferma
        wasLandscape = Self.interfaceIsLandscape
        OrientationLock.set(.landscape)
        ScreenWake.keepAwake(true, by: screenWakeKey)      // lo schermo non si spegne
        model.setup(app: app,
                    layout: MultiViewLayout(rawValue: savedLayout) ?? .quad,
                    candidates: initialCandidates())
        guard let first = model.firstURL else { return }
        // Controllo VPN prima di aprire i flussi.
        let vpn = VPNMonitor.shared
        vpn.refresh()
        if vpn.needsGate(for: first) {
            showControls = false
            vpnGate = true
            return
        }
        beginPlayback()
    }

    /// Avvio dei lettori (subito, o quando il controllo VPN dà il via).
    private func beginPlayback() {
        vpnGate = false
        guard !closing, !model.running else { return }
        model.startAll()
        revealControls()
    }

    /// Chiusura voluta (pulsante, VPN annullata, promemoria).
    private func close() {
        guard !closing else { return }
        closing = true
        teardown()
        dismiss()
    }

    private func teardown() {
        guard !tornDown else { return }
        tornDown = true
        hideTask?.cancel()
        fullOpenTask?.cancel(); fullOpenTask = nil
        model.stopAll()
        model.releaseLentPlayer()
        ScreenWake.keepAwake(false, by: screenWakeKey)
        if !wasLandscape { OrientationLock.set(.portrait) }
        OrientationLock.unlock()
    }

    private func revealControls() {
        showControls = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { showControls = false }
        }
    }

    // MARK: - scelta canale e schermo intero

    private func openPicker(_ tile: MultiViewTile) {
        model.select(tile)
        pickerTile = tile
    }

    private func openFullScreen(_ tile: MultiViewTile) {
        guard !closing, fullOpenTask == nil,
              let url = app.client?.playbackURL(live: tile.channel) else { return }
        let id = tile.channel.streamId
        let list = channels.contains { $0.streamId == id } ? channels : [tile.channel]
        let index = list.firstIndex { $0.streamId == id } ?? 0
        model.select(tile)
        // Il riquadro passa il SUO lettore allo schermo intero: lo stesso flusso continua,
        // senza chiusura e riapertura. Molti server rifiutano per un po' lo stesso canale
        // appena chiuso dallo stesso account (restava su "Riconnessione…", mentre un altro
        // canale partiva subito).
        let lent = model.lendPlayer(from: tile)
        // Un flusso alla volta: molti fornitori limitano le connessioni contemporanee.
        model.stopAll()
        app.noteRecentChannel(id)
        // Al ritorno: se nel player si è cambiato canale, il riquadro lo segue.
        UserDefaults.standard.set(id, forKey: "lastLiveChannel")
        fullTileID = tile.id
        fullOpen = true
        // Lo schermo intero decide da sé (acceso solo mentre il video va sull'iPhone).
        ScreenWake.keepAwake(false, by: screenWakeKey)
        hideTask?.cancel()
        let launch = LiveLaunch(url: url, channels: list, index: index, player: lent)
        if lent != nil {
            fullScreen = launch
            return
        }
        // Riquadro non in riproduzione: apertura normale dopo la chiusura dei flussi.
        fullOpenTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            fullOpenTask = nil
            guard !Task.isCancelled, !closing, !tornDown, fullOpen else { return }
            fullScreen = launch
        }
    }

    private func returnFromFullScreen() {
        fullOpen = false
        if closeAfterFullScreen {
            closeAfterFullScreen = false
            close()
            return
        }
        guard !closing, !tornDown else { return }
        // Il player ha riacceso lo standby e sbloccato la rotazione: ripristina.
        ScreenWake.keepAwake(true, by: screenWakeKey)
        OrientationLock.set(.landscape)
        Task {
            // OrientationLock.unlock() del player agisce dopo 0,6 s: ribadisci l'orizzontale.
            for delay in [900_000_000, 1_600_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                if closing || tornDown || fullOpen { return }
                OrientationLock.set(.landscape)
            }
        }
        if let tid = fullTileID, let tile = model.tiles.first(where: { $0.id == tid }),
           let last = UserDefaults.standard.string(forKey: "lastLiveChannel"),
           last != tile.channel.streamId,
           let ch = channels.first(where: { $0.streamId == last }) {
            model.setChannel(ch, for: tile)      // lettori fermi: parte con startAll qui sotto
            model.select(tile)
        }
        // Il riquadro riprende il lettore dello schermo intero (se è ancora sul suo canale).
        model.takeBackLentPlayer()
        fullTileID = nil
        model.startAll()
        revealControls()
    }

    // MARK: - canali iniziali

    /// Ordine di riempimento: visti di recente, preferiti, la categoria aperta in Live TV,
    /// poi tutti gli altri.
    private func initialCandidates() -> [XtreamLiveStream] {
        var byId: [String: XtreamLiveStream] = [:]
        for ch in channels where byId[ch.streamId] == nil { byId[ch.streamId] = ch }
        var out: [XtreamLiveStream] = []
        var seen = Set<String>()
        func add(_ ch: XtreamLiveStream) {
            guard !ch.streamId.isEmpty, !seen.contains(ch.streamId) else { return }
            seen.insert(ch.streamId)
            out.append(ch)
        }
        for id in app.recentChannelIDs { if let ch = byId[id] { add(ch) } }
        for ch in channels where app.isFavorite("live", ch.streamId) { add(ch) }
        for ch in categoryChannels { add(ch) }
        for ch in channels { add(ch) }
        return out
    }

    private static var interfaceIsLandscape: Bool {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return false }
        return scene.interfaceOrientation.isLandscape   // effectiveGeometry è solo iOS 26+
    }
}

// MARK: - Riquadro

struct MultiViewTileView: View {
    @ObservedObject var tile: MultiViewTile
    let selected: Bool
    /// Riquadro fermo (abbonamento con una sola connessione): mostra "Tocca per guardare".
    var idle: Bool = false
    var singleConnection: Bool = false
    let insets: EdgeInsets
    let onTap: () -> Void
    let onDoubleTap: () -> Void
    let onLongPress: () -> Void
    let onRetry: () -> Void

    var body: some View {
        ZStack {
            Color.black
            // Superficie nuova per ogni lettore (cambio canale / riprova).
            VLCVideoSurface(controller: tile.vlc)
                .id(ObjectIdentifier(tile.vlc))
                .allowsHitTesting(false)

            // Gesti sopra il video (la vista UIKit di VLC non li inoltrerebbe).
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onDoubleTap() }
                .onTapGesture { onTap() }
                .onLongPressGesture(minimumDuration: 0.5) { onLongPress() }

            if idle {
                VStack(spacing: 6) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 30))
                    Text(tile.channel.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("Tocca per guardare")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .allowsHitTesting(false)
            } else {
                MultiViewTileStatus(vlc: tile.vlc, noURL: tile.noURL,
                                    singleConnection: singleConnection, onRetry: onRetry)
            }

            nameBadge
                .padding(.top, insets.top + 8)
                .padding(.leading, insets.leading + 8)
                .padding(.trailing, insets.trailing + 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
        }
        .overlay(
            Rectangle()
                .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.08),
                              lineWidth: selected ? 3 : 1)
                .allowsHitTesting(false)
        )
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tile.channel.name + (selected ? ", audio attivo" : ""))
        .accessibilityAction(named: "Seleziona") { onTap() }
        .accessibilityAction(named: "Schermo intero") { onDoubleTap() }
        .accessibilityAction(named: "Cambia canale") { onLongPress() }
    }

    private var nameBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: selected ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.caption2)
                .foregroundStyle(selected ? Color.accentColor : Color.white.opacity(0.7))
            Text(tile.channel.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.55), in: Capsule())
    }
}

/// Stato del riquadro: caricamento, riconnessione, errore con "Riprova".
struct MultiViewTileStatus: View {
    @ObservedObject var vlc: VLCController
    let noURL: Bool
    var singleConnection: Bool = false
    let onRetry: () -> Void

    var body: some View {
        if noURL || vlc.failed {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                Text(noURL ? "Canale non disponibile" : "Impossibile riprodurre")
                    .font(.caption.weight(.semibold))
                if !noURL {
                    Text("Alcuni fornitori limitano le visioni contemporanee.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
                Button(action: onRetry) {
                    Label("Riprova", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .foregroundStyle(.white)
            .padding(10)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            .padding(8)
        } else if vlc.reconnecting {
            VStack(spacing: 6) {
                ProgressView().tint(.white)
                // Con una sola connessione il server libera quella di prima dopo 10-40 s.
                Text(singleConnection ? "Attendo che il server liberi la connessione…" : "Riconnessione…")
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .allowsHitTesting(false)
        } else if vlc.buffering {
            ProgressView()
                .tint(.white)
                .allowsHitTesting(false)
        }
    }
}


/// Multischermo sulla TV: AirPlay "video" manda alla TV un solo flusso alla volta,
/// quindi per vedere più canali si usa la duplicazione dello schermo (la TV mostra
/// lo schermo dell'iPhone, già in orizzontale e senza pulsanti dopo pochi secondi).
struct MultiViewTVHelp: View {
    @Environment(\.dismiss) private var dismiss
    @State private var mirroring = UIScreen.main.isCaptured

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(mirroring ? "Duplicazione attiva: la TV mostra il multischermo"
                                    : "Duplicazione non attiva",
                          systemImage: mirroring ? "checkmark.circle.fill" : "rectangle.on.rectangle.slash")
                        .foregroundStyle(mirroring ? Color.green : Color.secondary)
                }
                Section("Come fare") {
                    Label("Apri il Centro di Controllo (scorri dall'angolo in alto a destra).", systemImage: "1.circle")
                    Label("Tocca «Duplica schermo» e scegli la TV Samsung.", systemImage: "2.circle")
                    Label("Torna qui: la griglia dei canali va a tutto schermo sulla TV e i pulsanti spariscono dopo pochi secondi.", systemImage: "3.circle")
                    Label("L'audio è quello del riquadro selezionato: tocca un riquadro per cambiarlo.", systemImage: "speaker.wave.2")
                }
                Section {
                    Text("Il pulsante AirPlay del lettore manda alla TV un solo canale: per vederne più insieme serve «Duplica schermo». L'iPhone deve restare acceso con Tecno aperta. Se l'abbonamento ammette una sola connessione, anche sulla TV è dal vivo un riquadro alla volta.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Multischermo sulla TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                mirroring = UIScreen.main.isCaptured
            }
        }
    }
}

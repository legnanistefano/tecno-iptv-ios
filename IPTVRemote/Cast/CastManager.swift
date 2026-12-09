import Foundation
import Combine
import GoogleCast

/// Un Chromecast (o TV con Google Cast) trovato sulla rete Wi-Fi.
struct CastDevice: Identifiable, Equatable {
    let id: String          // GCKDevice.uniqueID
    let name: String
    let model: String?
}

/// Contenuto da mandare al Chromecast.
struct CastMedia: Equatable {
    let url: URL
    let title: String
    let live: Bool
    let startSeconds: Double
    let contentType: String
}

/// Apertura del pannello Chromecast dal player (vedi PlayerView, menu "…").
struct ChromecastLaunch: Identifiable {
    let id = UUID()
    let url: URL
    let start: Double
}

/// Trasmissione a Chromecast con il Google Cast SDK (ricevitore "Default Media
/// Receiver", CC1AD845: legge solo HLS e MP4, come AirPlay).
///
/// Il contesto del SDK si crea solo la prima volta che si apre il pannello
/// (così il permesso "Rete locale" compare solo a chi usa Chromecast).
/// Lo stato si legge a intervalli regolari dal SDK mentre il pannello è aperto
/// o una connessione/caricamento è in corso: niente delegate da registrare.
@MainActor
final class CastManager: ObservableObject {
    static let shared = CastManager()

    enum Connection: Equatable { case disconnected, connecting, connected, disconnecting }
    enum Playback: Equatable { case idle, loading, buffering, playing, paused }

    // Ricerca
    @Published private(set) var devices: [CastDevice] = []
    @Published private(set) var searching = false

    // Sessione
    @Published private(set) var connection: Connection = .disconnected
    @Published private(set) var connectedDeviceID: String?
    @Published private(set) var connectedDeviceName: String?
    /// Nome del dispositivo a cui ci si sta collegando (per "Connessione a …").
    @Published private(set) var connectingName: String?

    // Riproduzione sulla TV
    @Published private(set) var playback: Playback = .idle
    @Published private(set) var mediaTitle: String?
    @Published private(set) var isLive = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var volume: Float = 0.5
    /// Caricamento chiesto al Chromecast e non ancora partito.
    @Published private(set) var loading = false

    @Published var errorText: String?
    /// La TV ha avuto un errore (di solito 403: il server tiene ancora la connessione
    /// dell'iPhone) e si riprova da soli: testo da mostrare nel pannello.
    @Published private(set) var retryText: String?

    private var gckDevices: [String: GCKDevice] = [:]
    private var pendingMedia: CastMedia?        // da caricare appena la sessione è collegata
    private var pendingDevice: GCKDevice?       // da collegare appena finisce la sessione precedente
    private var loadRequest: GCKRequest?
    private var connectStartedAt: Date?
    private var lastMedia: CastMedia?
    private var uiActive = false
    private var pollTask: Task<Void, Never>?
    private var retryStartedAt: Date?
    private var retryCount = 0
    private var retryTask: Task<Void, Never>?

    private init() {}

    // MARK: - avvio / pausa (pannello aperto o chiuso)

    /// Pannello aperto: prepara il SDK, cerca i dispositivi, aggiorna lo stato.
    func activate() {
        setUpIfNeeded()
        uiActive = true
        let dm = GCKCastContext.sharedInstance().discoveryManager
        if !dm.discoveryActive { dm.startDiscovery() }
        refresh()
        startPolling()
    }

    /// Pannello chiuso: la ricerca si ferma (batteria); la sessione resta aperta
    /// e la TV continua a trasmettere.
    func deactivate() {
        uiActive = false
        guard GCKCastContext.isSharedInstanceInitialized() else { return }
        GCKCastContext.sharedInstance().discoveryManager.stopDiscovery()
        searching = false
    }

    private func setUpIfNeeded() {
        guard !GCKCastContext.isSharedInstanceInitialized() else { return }
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        // I tasti del volume dell'iPhone regolano la TV mentre si trasmette.
        options.physicalVolumeButtonsWillControlDeviceVolume = true
        // La ricerca parte solo col pannello aperto.
        options.disableDiscoveryAutostart = true
        // "Disconnetti" chiude anche il ricevitore sulla TV.
        options.stopReceiverApplicationWhenEndingSession = true
        GCKCastContext.setSharedInstanceWith(options)
        // I comandi sono nel nostro pannello: niente schermata espansa del SDK.
        GCKCastContext.sharedInstance().useDefaultExpandedMediaControls = false
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // A pannello chiuso basta un controllo più rado (si segue comunque la TV
                // per accorgersi se si ferma: PlayerView fa ripartire VLC).
                let interval: UInt64 = (self?.uiActive ?? false) ? 500_000_000 : 1_500_000_000
                try? await Task.sleep(nanoseconds: interval)
                guard let self, !Task.isCancelled else { return }
                self.refresh()
                // Pannello chiuso e nulla in sospeso né in onda: smetti di interrogare il SDK.
                if !self.uiActive && self.pendingMedia == nil && self.pendingDevice == nil
                    && self.loadRequest == nil && self.connection != .connecting
                    && !(self.connection == .connected && (self.playback != .idle || self.loading))
                    && self.retryTask == nil {
                    self.pollTask = nil
                    return
                }
            }
        }
    }

    // MARK: - stato

    /// Sulla TV c'è qualcosa in riproduzione (o in arrivo) da questa sessione.
    var hasMedia: Bool {
        connection == .connected && playback != .idle
    }

    /// La TV sta trasmettendo o sta per farlo (collegamento/caricamento in corso).
    var isCasting: Bool {
        if pendingMedia != nil || retryTask != nil { return true }
        return connection == .connected && (playback != .idle || loading)
    }

    private func refresh() {
        guard GCKCastContext.isSharedInstanceInitialized() else { return }
        let ctx = GCKCastContext.sharedInstance()

        // Dispositivi trovati
        let dm = ctx.discoveryManager
        var list: [CastDevice] = []
        var objs: [String: GCKDevice] = [:]
        for i in 0..<dm.deviceCount {
            let d = dm.device(at: i)
            let name = (d.friendlyName?.isEmpty == false ? d.friendlyName : nil) ?? d.modelName ?? "Chromecast"
            list.append(CastDevice(id: d.uniqueID, name: name, model: d.modelName))
            objs[d.uniqueID] = d
        }
        gckDevices = objs
        if list != devices { devices = list }
        let active = uiActive && dm.discoveryActive
        if active != searching { searching = active }

        // Sessione
        let sm = ctx.sessionManager
        let previous = connection
        let now = Self.mapState(sm.connectionState)
        if now != connection { connection = now }
        let session = sm.currentCastSession
        let devID = session?.device.uniqueID
        let devName = session?.device.friendlyName
        if devID != connectedDeviceID { connectedDeviceID = devID }
        if devName != connectedDeviceName { connectedDeviceName = devName }

        switch now {
        case .connected:
            connectingName = nil
            connectStartedAt = nil
            if let s = session {
                let v = s.currentDeviceVolume
                if abs(v - volume) > 0.005 { volume = v }
            }
            if let m = pendingMedia {
                pendingMedia = nil
                send(m)
            }
        case .disconnected:
            if let d = pendingDevice {
                // Sessione precedente chiusa: ora collega quello scelto.
                pendingDevice = nil
                connectingName = Self.name(of: d)
                connectStartedAt = Date()
                if !sm.startSession(with: d) { failConnection(Self.name(of: d)) }
            } else if pendingMedia != nil, let t = connectStartedAt,
                      previous == .connecting || Date().timeIntervalSince(t) > 6 {
                // Il collegamento è caduto (o non è mai partito).
                failConnection(connectingName ?? "il Chromecast")
            } else if pendingMedia == nil {
                connectingName = nil
            }
        case .connecting, .disconnecting:
            break
        }

        // Riproduzione
        refreshMedia(session?.remoteMediaClient, connected: now == .connected)
    }

    private func refreshMedia(_ client: GCKRemoteMediaClient?, connected: Bool) {
        guard connected, let client else {
            // Sessione chiusa: nessun tentativo da fare.
            if connection == .disconnected && (retryTask != nil || retryStartedAt != nil) { resetRetry() }
            if playback != .idle { playback = .idle }
            if loading && pendingMedia == nil && connection == .disconnected { loading = false }
            return
        }
        // Esito della richiesta di caricamento.
        if let r = loadRequest, !r.inProgress {
            loadRequest = nil
            if let e = r.error, !scheduleRetry() {
                loading = false
                errorText = Self.loadErrorText(e.localizedDescription)
            }
        }
        guard let status = client.mediaStatus else {
            if playback != .idle { playback = .idle }
            return
        }
        let state: Playback
        switch status.playerState {
        case .playing: state = .playing
        case .paused: state = .paused
        case .buffering: state = .buffering
        case .loading: state = .loading
        default: state = .idle
        }
        // Finché la richiesta di caricamento è in corso lo stato può essere ancora quello
        // del contenuto precedente: si decide solo a richiesta conclusa.
        if state != .idle {
            if loading && loadRequest == nil { loading = false }
            if state == .playing && (retryTask != nil || retryStartedAt != nil) { resetRetry() }
        } else if loadRequest == nil && retryTask == nil && status.idleReason == .error && (loading || playback != .idle) {
            // Il Chromecast non è riuscito ad aprire il flusso (o l'ha perso): di solito
            // il server tiene ancora la connessione dell'iPhone, quindi si riprova.
            if !scheduleRetry() {
                loading = false
                loadRequest = nil
                errorText = Self.loadErrorText(nil)
            }
        } else if status.idleReason == .finished || status.idleReason == .cancelled {
            if loading && loadRequest == nil { loading = false }
        }
        if state != playback { playback = state }

        let info = status.mediaInformation
        let title = info?.metadata?.string(forKey: kGCKMetadataKeyTitle) ?? lastMedia?.title
        if title != mediaTitle { mediaTitle = title }
        let live = info.map { $0.streamType == .live } ?? (lastMedia?.live ?? false)
        if live != isLive { isLive = live }
        let dur = info?.streamDuration ?? 0
        let d = (dur.isFinite && dur > 0) ? dur : 0
        if d != duration { duration = d }
        if state != .idle {
            let p = client.approximateStreamPosition()
            if p.isFinite, p >= 0, abs(p - position) > 0.2 { position = p }
        }
    }

    // MARK: - collegamento

    /// Collega `device` e ci manda `media` (se è già collegato, carica subito).
    func cast(_ media: CastMedia, to device: CastDevice) {
        setUpIfNeeded()
        errorText = nil
        resetRetry()
        guard let gck = gckDevices[device.id] else {
            errorText = "\(device.name) non è più raggiungibile. Riprova la ricerca."
            return
        }
        // Nuovo contenuto: niente posizione rimasta dalla trasmissione precedente.
        position = media.live ? 0 : max(0, media.startSeconds)
        duration = 0
        let sm = GCKCastContext.sharedInstance().sessionManager
        let state = Self.mapState(sm.connectionState)
        if state == .connected && connectedDeviceID == device.id {
            loadMedia(media)
            return
        }
        pendingMedia = media
        loading = true
        lastMedia = media
        connectingName = device.name
        connectStartedAt = Date()
        if state == .disconnected {
            if !sm.startSession(with: gck) { failConnection(device.name) }
        } else {
            // Collegato (o in collegamento) a un altro: chiudi e poi passa a questo.
            pendingDevice = gck
            sm.endSessionAndStopCasting(true)
        }
        startPolling()
    }

    /// Chiude la sessione e ferma la riproduzione sulla TV.
    func disconnect() {
        resetRetry()
        connectStartedAt = nil
        pendingMedia = nil
        pendingDevice = nil
        loadRequest = nil
        loading = false
        connectingName = nil
        guard GCKCastContext.isSharedInstanceInitialized() else { return }
        GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true)
        refresh()
    }

    private func failConnection(_ name: String) {
        connectStartedAt = nil
        pendingMedia = nil
        pendingDevice = nil
        loading = false
        connectingName = nil
        errorText = "Connessione a \(name) non riuscita. Controlla che iPhone e Chromecast siano sulla stessa rete Wi-Fi."
    }

    // MARK: - riproduzione

    /// Carica un contenuto sul Chromecast collegato (se il collegamento è in corso,
    /// parte appena è pronto).
    func loadMedia(url: URL, title: String, live: Bool, startSeconds: Double, contentType: String) {
        loadMedia(CastMedia(url: url, title: title, live: live, startSeconds: startSeconds, contentType: contentType))
    }

    func loadMedia(_ media: CastMedia) {
        errorText = nil
        resetRetry()
        lastMedia = media
        position = media.live ? 0 : max(0, media.startSeconds)
        duration = 0
        loading = true
        guard GCKCastContext.isSharedInstanceInitialized() else { pendingMedia = media; return }
        let sm = GCKCastContext.sharedInstance().sessionManager
        if Self.mapState(sm.connectionState) == .connected {
            send(media)
        } else {
            pendingMedia = media
        }
        startPolling()
    }

    private func send(_ media: CastMedia) {
        guard let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient else {
            loading = false
            errorText = "Il Chromecast non è pronto. Riprova tra qualche secondo."
            return
        }
        let metadata = GCKMediaMetadata(metadataType: media.live ? .generic : .movie)
        metadata.setString(media.title, forKey: kGCKMetadataKeyTitle)
        if media.live { metadata.setString("Diretta", forKey: kGCKMetadataKeySubtitle) }

        let info = GCKMediaInformationBuilder(contentURL: media.url)
        info.streamType = media.live ? .live : .buffered
        info.contentType = media.contentType
        info.metadata = metadata

        let request = GCKMediaLoadRequestDataBuilder()
        request.mediaInformation = info.build()
        request.autoplay = NSNumber(value: true)
        if !media.live && media.startSeconds > 5 { request.startTime = media.startSeconds }

        lastMedia = media
        mediaTitle = media.title
        isLive = media.live
        position = media.live ? 0 : max(0, media.startSeconds)
        duration = 0
        loading = true
        loadRequest = client.loadMedia(with: request.build())
    }

    func togglePlayPause() {
        guard let client = currentClient else { return }
        if playback == .playing || playback == .buffering {
            client.pause()
            playback = .paused
        } else {
            client.play()
            playback = .playing
        }
    }

    /// Salto a un punto preciso (solo on-demand).
    func seek(to seconds: Double) {
        guard let client = currentClient, !isLive else { return }
        let o = GCKMediaSeekOptions()
        o.interval = max(0, seconds)
        o.relative = false
        o.resumeState = .unchanged
        client.seek(with: o)
        position = max(0, seconds)
    }

    /// ±secondi rispetto al punto attuale (solo on-demand).
    func skip(_ seconds: Double) {
        let target = position + seconds
        seek(to: duration > 0 ? min(target, max(0, duration - 1)) : target)
    }

    /// Volume della TV (0…1).
    func setVolume(_ v: Float) {
        let value = min(max(v, 0), 1)
        volume = value
        GCKCastContext.sharedInstance().sessionManager.currentCastSession?.setDeviceVolume(value)
    }

    /// Ferma la riproduzione sulla TV (resta collegato).
    func stopMedia() {
        resetRetry()
        loadRequest = nil
        loading = false
        currentClient?.stop()
        playback = .idle
    }

    // MARK: - riprova (connessione unica occupata)

    /// La TV non ha aperto il flusso: molti abbonamenti ammettono UNA connessione e il
    /// server tiene quella dell'iPhone per 10–40 s dopo che VLC si è fermato (403).
    /// Si riprova dopo 10 s e poi ogni 15 s, per al massimo 120 s.
    /// Restituisce false se non si riprova più (si mostra l'errore).
    private func scheduleRetry() -> Bool {
        if retryTask != nil { return true }
        guard let m = lastMedia, connection == .connected else { return false }
        let start = retryStartedAt ?? Date()
        retryStartedAt = start
        guard Date().timeIntervalSince(start) < 120 else { resetRetry(); return false }
        retryCount += 1
        retryText = "La TV aspetta che il server liberi la connessione… (tentativo \(retryCount + 1))"
        loading = true
        let delay: UInt64 = retryCount == 1 ? 10 : 15
        let resume = CastMedia(url: m.url, title: m.title, live: m.live,
                               startSeconds: m.live ? 0 : (position > 5 ? position : m.startSeconds),
                               contentType: m.contentType)
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            if self.connection == .connected { self.send(resume) }
        }
        startPolling()
        return true
    }

    private func resetRetry() {
        retryTask?.cancel()
        retryTask = nil
        retryStartedAt = nil
        retryCount = 0
        if retryText != nil { retryText = nil }
    }

    private var currentClient: GCKRemoteMediaClient? {
        guard GCKCastContext.isSharedInstanceInitialized() else { return nil }
        return GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient
    }

    // MARK: - regole sui flussi

    /// URL che il Default Media Receiver sa aprire (stesse regole di AirPlay):
    /// HLS o MP4 in rete. I file sull'iPhone (download, registrazioni) no.
    static func castableURL(_ url: URL) -> URL? {
        guard !url.isFileURL else { return nil }
        return AirPlayPlayerView.compatibleURL(url)
    }

    /// Tipo MIME da dichiarare al ricevitore.
    static func contentType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "m3u8": return "application/x-mpegURL"
        default: return "video/mp4"     // mp4 / m4v / mov (H.264)
        }
    }

    private static func mapState(_ s: GCKConnectionState) -> Connection {
        switch s {
        case .connected: return .connected
        case .connecting: return .connecting
        case .disconnecting: return .disconnecting
        default: return .disconnected
        }
    }

    private static func name(of d: GCKDevice) -> String {
        if let n = d.friendlyName, !n.isEmpty { return n }
        return d.modelName ?? "il Chromecast"
    }

    private static func loadErrorText(_ detail: String?) -> String {
        var s = "Il Chromecast non riesce ad aprire questo flusso. Accetta solo HLS o MP4 e alcuni server IPTV non permettono la trasmissione (o la bloccano senza VPN). Guardalo sull'iPhone o prova con AirPlay."
        if let detail, !detail.isEmpty { s += "\n\(detail)" }
        return s
    }
}

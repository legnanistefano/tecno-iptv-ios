import SwiftUI

/// Pannello "Trasmetti a Chromecast": cerca i dispositivi sulla rete Wi-Fi,
/// collega quello scelto, manda il flusso e poi fa da telecomando
/// (play/pausa, avanzamento per i film, volume, Ferma/Disconnetti).
///
/// Chi lo presenta (PlayerView) ferma VLC in `onStartedCasting` e lo fa ripartire
/// in `onStoppedCasting` (secondi raggiunti sulla TV) quando si chiude il pannello
/// e la TV non sta più trasmettendo.
struct CastPickerSheet: View {
    let url: URL
    let title: String
    let live: Bool
    var startSeconds: Double = 0
    var onStartedCasting: () -> Void = {}
    var onStoppedCasting: (Double) -> Void = { _ in }

    @ObservedObject private var cast = CastManager.shared
    @Environment(\.dismiss) private var dismiss

    @Binding var tookOver: Bool                  // la riproduzione è passata dall'iPhone alla TV (vive in PlayerView: sopravvive alla riapertura del pannello)
    @State private var slowSearch = false        // nessun dispositivo dopo qualche secondo
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var volumeDraft: Float?

    init(url: URL, title: String, live: Bool, startSeconds: Double = 0,
         tookOver: Binding<Bool> = .constant(false),
         onStartedCasting: @escaping () -> Void = {},
         onStoppedCasting: @escaping (Double) -> Void = { _ in }) {
        self.url = url
        self.title = title
        self.live = live
        self.startSeconds = startSeconds
        self._tookOver = tookOver
        self.onStartedCasting = onStartedCasting
        self.onStoppedCasting = onStoppedCasting
    }

    /// Indirizzo che il Chromecast sa aprire (nil: si guarda solo sull'iPhone).
    private var castURL: URL? { CastManager.castableURL(url) }

    private var showsRemote: Bool {
        cast.connection == .connected && (cast.hasMedia || cast.loading)
    }

    var body: some View {
        NavigationStack {
            Group {
                if castURL == nil {
                    unsupportedView
                } else if showsRemote {
                    remoteView
                } else {
                    pickerView
                }
            }
            .navigationTitle("Chromecast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .alert("Chromecast", isPresented: Binding(
            get: { cast.errorText != nil },
            set: { if !$0 { cast.errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cast.errorText ?? "")
        }
        .onAppear {
            guard castURL != nil else { return }
            cast.activate()
        }
        .task {
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            slowSearch = true
        }
        .onDisappear {
            cast.deactivate()
            // La TV non trasmette più (Ferma, Disconnetti o errore): si torna sull'iPhone.
            if tookOver && !cast.isCasting {
                tookOver = false
                onStoppedCasting(cast.position > 5 ? cast.position : startSeconds)
            }
        }
    }

    // MARK: - flusso non trasmissibile

    private var unsupportedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
            Text("Non trasmissibile a Chromecast")
                .font(.headline)
            Text(unsupportedReason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("OK") { dismiss() }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var unsupportedReason: String {
        if url.isFileURL {
            return "I file scaricati e le registrazioni restano sull'iPhone: il Chromecast può aprire solo flussi in rete."
        }
        if live {
            return "Il Chromecast accetta solo canali in HLS (.m3u8): questo canale si può guardare solo sull'iPhone."
        }
        return "Il Chromecast accetta solo HLS o MP4: MKV/AVI si possono guardare solo sull'iPhone."
    }

    // MARK: - scelta del dispositivo

    private var pickerView: some View {
        List {
            if let name = cast.connectingName, cast.connection != .connected {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Connessione a \(name)…")
                    }
                }
            }
            if cast.connection == .connected {
                Section {
                    Label("Collegato a \(cast.connectedDeviceName ?? "Chromecast")", systemImage: "tv.fill")
                    Button { startHere() } label: {
                        Label("Trasmetti qui «\(title)»", systemImage: "play.fill")
                    }
                    Button(role: .destructive) { cast.disconnect() } label: {
                        Label("Disconnetti", systemImage: "xmark.circle")
                    }
                }
            }
            Section {
                if cast.devices.isEmpty {
                    HStack(spacing: 12) {
                        if cast.searching { ProgressView() }
                        Text(cast.searching ? "Ricerca dei Chromecast sulla rete Wi-Fi…" : "Nessun dispositivo trovato")
                            .foregroundStyle(.secondary)
                    }
                    if slowSearch {
                        Text("iPhone e Chromecast devono essere sulla stessa rete Wi-Fi. Se hai negato l'accesso, attivalo in Impostazioni › Tecno › Rete locale.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(cast.devices) { d in
                    Button { start(on: d) } label: { deviceRow(d) }
                        .disabled(cast.connectingName != nil && cast.connection != .connected)
                }
            } header: {
                HStack(spacing: 6) {
                    Text("Dispositivi")
                    if cast.searching && !cast.devices.isEmpty { ProgressView().scaleEffect(0.7) }
                }
            } footer: {
                Text("Il Chromecast scarica il flusso da solo, senza passare dall'iPhone (né dalla sua VPN). Durante la trasmissione il video sull'iPhone si ferma.")
            }
        }
    }

    private func deviceRow(_ d: CastDevice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "tv")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name).foregroundStyle(.primary).lineLimit(1)
                if let m = d.model, !m.isEmpty, m != d.name {
                    Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if cast.connection == .connected && cast.connectedDeviceID == d.id {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
            }
        }
    }

    // MARK: - telecomando

    private var remoteView: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Image(systemName: "tv.and.mediabox")
                        .font(.system(size: 40))
                        .foregroundStyle(Color.accentColor)
                    Text("In onda su \(cast.connectedDeviceName ?? "Chromecast")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(cast.mediaTitle ?? title)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if cast.loading || cast.playback == .buffering || cast.playback == .loading {
                            ProgressView().scaleEffect(0.7)
                        }
                        if cast.isLive {
                            Circle().fill(.red).frame(width: 7, height: 7)
                        }
                        Text(stateLabel).font(.caption).foregroundStyle(.secondary)
                    }
                    if let r = cast.retryText {
                        Text(r)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                        Text("L'abbonamento ammette una sola connessione: il server libera quella dell'iPhone dopo qualche decina di secondi.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.top, 8)

                if !cast.isLive && cast.duration > 0 {
                    progressBar
                }

                transport

                volumeRow

                if let shown = cast.mediaTitle, shown != title {
                    Button { startHere() } label: {
                        Label("Trasmetti «\(title)» al suo posto", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: 12) {
                    Button { cast.stopMedia() } label: {
                        Label("Ferma", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button(role: .destructive) {
                        cast.disconnect()
                        dismiss()
                    } label: {
                        Label("Disconnetti", systemImage: "xmark.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Text(tookOver ? "Puoi chiudere: la TV continua a trasmettere. Con Disconnetti il video riprende sull'iPhone."
                              : "Puoi chiudere: la TV continua a trasmettere.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    private var stateLabel: String {
        if cast.loading { return "Caricamento sul Chromecast…" }
        switch cast.playback {
        case .playing: return cast.isLive ? "Diretta in riproduzione" : "In riproduzione"
        case .paused: return "In pausa"
        case .buffering: return "Caricamento…"
        case .loading: return "Caricamento sul Chromecast…"
        case .idle: return "Fermo"
        }
    }

    private var progressBar: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : min(cast.position, cast.duration) },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(cast.duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = min(cast.position, cast.duration)
                    } else {
                        cast.seek(to: scrubValue)
                    }
                    scrubbing = editing
                }
            )
            HStack {
                Text(Self.clock(scrubbing ? scrubValue : cast.position))
                Spacer()
                Text("-" + Self.clock(max(0, cast.duration - (scrubbing ? scrubValue : cast.position))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack(spacing: 40) {
            if !cast.isLive {
                Button { cast.skip(-10) } label: { Image(systemName: "gobackward.10") }
                    .accessibilityLabel("Indietro 10 secondi")
            }
            Button { cast.togglePlayPause() } label: {
                Image(systemName: cast.playback == .playing || cast.playback == .buffering ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 60))
            }
            .accessibilityLabel(cast.playback == .playing ? "Pausa" : "Riproduci")
            if !cast.isLive {
                Button { cast.skip(30) } label: { Image(systemName: "goforward.30") }
                    .accessibilityLabel("Avanti 30 secondi")
            }
        }
        .font(.title)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .disabled(cast.loading)
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { volumeDraft ?? cast.volume },
                    set: { v in
                        volumeDraft = v
                        cast.setVolume(v)
                    }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    if !editing { volumeDraft = nil }
                }
            )
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
        }
        .accessibilityLabel("Volume della TV")
    }

    // MARK: - azioni

    private var media: CastMedia? {
        guard let u = castURL else { return nil }
        return CastMedia(url: u, title: title, live: live,
                         startSeconds: live ? 0 : startSeconds,
                         contentType: CastManager.contentType(for: u))
    }

    /// Tocco su un dispositivo: ferma l'iPhone (molti abbonamenti IPTV ammettono
    /// una sola connessione alla volta) e manda il flusso alla TV.
    private func start(on device: CastDevice) {
        guard let m = media else { return }
        takeOver()
        cast.cast(m, to: device)
    }

    /// Trasmette il contenuto di questo player sul Chromecast già collegato.
    private func startHere() {
        guard let m = media else { return }
        takeOver()
        cast.loadMedia(m)
    }

    private func takeOver() {
        guard !tookOver else { return }
        tookOver = true
        onStartedCasting()
    }

    private static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.isFinite ? seconds : 0))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}

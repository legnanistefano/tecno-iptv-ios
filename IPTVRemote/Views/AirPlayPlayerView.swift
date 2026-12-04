import SwiftUI
import AVKit
import AVFoundation

/// Modalità "Trasmetti su TV / Auto": usa il lettore di sistema (AVPlayer) perché
/// è l'unico che iOS sa inviare via AirPlay — a una Apple TV, a una smart TV
/// AirPlay o, con CarPlay collegato e l'auto FERMA, allo schermo dell'auto
/// (iOS 26.4+, solo sulle auto che supportano "AirPlay video in CarPlay").
/// VLC resta il lettore normale sull'iPhone: questa modalità vale solo per HLS/MP4.
struct AirPlayPlayerView: View {
    let url: URL
    let title: String
    var startSeconds: Double = 0
    let onClose: (Double) -> Void

    @StateObject private var model = AirPlayPlaybackModel()

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            SystemPlayerController(player: model.player)
                .ignoresSafeArea()

            HStack(spacing: 10) {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Chiudi")
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(model.onExternalScreen ? "In onda sullo schermo esterno" : "Tocca l'icona AirPlay e scegli TV o auto")
                        .font(.caption2).foregroundStyle(.white.opacity(0.75))
                }
                .foregroundStyle(.white)
                Spacer()
                AirPlayRouteButton()
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            if model.onExternalScreen {
                VStack(spacing: 10) {
                    Image(systemName: "airplayvideo").font(.system(size: 52))
                    Text("Video sullo schermo esterno").font(.headline)
                    Text("In auto il video si vede solo a veicolo fermo:\nin marcia iOS passa automaticamente al solo audio.")
                        .font(.caption).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .alert("Non trasmissibile", isPresented: Binding(
            get: { model.errorText != nil },
            set: { if !$0 { model.errorText = nil } }
        )) {
            Button("OK") { close() }
        } message: {
            Text(model.errorText ?? "")
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.play(url, startSeconds: startSeconds)
        }
        .onDisappear {
            // Il blocco schermo lo gestisce PlayerView (teardown): qui VLC sta già ripartendo.
            model.stop()
        }
    }

    /// Chi la mostra (PlayerView) la toglie dallo schermo in `onClose`.
    private func close() {
        let secs = model.currentSeconds
        model.stop()
        onClose(secs)
    }

    /// URL adatta ad AirPlay: HLS o MP4. Per i canali Xtream il .ts si riscrive in .m3u8.
    static func compatibleURL(_ url: URL) -> URL? {
        switch url.pathExtension.lowercased() {
        case "m3u8", "mp4", "m4v", "mov":
            return url
        case "ts":
            // Registrazioni (file .ts locali): non esiste una versione .m3u8 da trasmettere.
            return url.isFileURL ? nil : url.deletingPathExtension().appendingPathExtension("m3u8")
        default:
            return nil   // mkv / avi / flussi grezzi: AVPlayer non li apre
        }
    }
}

/// Pulsante di sistema per scegliere TV / auto (AirPlay).
struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = true
        v.tintColor = .white
        v.activeTintColor = .systemBlue
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// AVPlayerViewController: comandi di sistema, AirPlay e Picture in Picture inclusi.
struct SystemPlayerController: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.updatesNowPlayingInfoCenter = true
        vc.videoGravity = .resizeAspect
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }
}

@MainActor
final class AirPlayPlaybackModel: ObservableObject {
    let player = AVPlayer()
    @Published var onExternalScreen = false
    @Published var errorText: String?
    private var observations: [NSKeyValueObservation] = []

    init() {
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        observations.append(player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] p, _ in
            let active = p.isExternalPlaybackActive
            Task { @MainActor in self?.onExternalScreen = active }
        })
    }

    var currentSeconds: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? s : 0
    }

    func play(_ url: URL, startSeconds: Double) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? session.setActive(true)
        let item = AVPlayerItem(url: url)
        observations.append(item.observe(\.status, options: [.new]) { [weak self] it, _ in
            guard it.status == .failed else { return }
            let msg = it.error?.localizedDescription ?? ""
            Task { @MainActor in
                self?.errorText = "Questo flusso non è compatibile con AirPlay (serve HLS o MP4). Usa il lettore normale sull'iPhone.\n\(msg)"
            }
        })
        player.replaceCurrentItem(with: item)
        if startSeconds > 5 {
            player.seek(to: CMTime(seconds: startSeconds, preferredTimescale: 600))
        }
        player.play()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

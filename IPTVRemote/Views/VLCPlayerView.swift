import SwiftUI
import AVFoundation
import MobileVLCKit

/// Lettore basato su libVLC (MobileVLCKit): riproduce QUALSIASI formato/codec IPTV
/// — MPEG-TS, HLS, HEVC, MKV, AVI — esattamente come faceva l'app Android.
/// AVPlayer di iOS invece suona solo l'audio di molti flussi IPTV lasciando il
/// video fermo: per questo qui usiamo VLC.
final class VLCController: NSObject, ObservableObject {

    let player = VLCMediaPlayer()

    @Published var buffering = true
    @Published var playing = false
    @Published var position: Double = 0      // 0...1
    @Published var elapsed = "0:00"
    @Published var remaining = ""
    @Published var seekable = false
    @Published var failed = false

    private var startMs: Int32 = 0
    private var didResume = false
    /// Secondi trascorsi, per salvare la ripresa visione (solo on-demand).
    var onTick: ((Double) -> Void)?

    override init() {
        super.init()
        player.delegate = self
    }

    /// Prepara la sessione audio (playback + schermo bloccato).
    static func activateAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func configure(url: URL, startSeconds: Double) {
        startMs = Int32(max(0, startSeconds) * 1000)
        let media = VLCMedia(url: url)
        // Caching di rete: flussi live più stabili senza troppa latenza.
        media.addOption(":network-caching=1500")
        media.addOption(":http-reconnect")
        player.media = media
    }

    func attach(_ view: UIView) { player.drawable = view }
    func play() { player.play() }
    func toggle() { player.isPlaying ? player.pause() : player.play() }
    func stop() { player.stop() }

    func seek(fraction f: Double) {
        player.position = Float(min(max(f, 0), 1))
    }
    func skip(_ seconds: Int32) {
        let cur = player.time?.intValue ?? 0
        player.time = VLCTime(int: cur + seconds * 1000)
    }
    var currentSeconds: Double { Double(player.time?.intValue ?? 0) / 1000.0 }
}

extension VLCController: VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification!) {
        DispatchQueue.main.async {
            self.playing = self.player.isPlaying
            switch self.player.state {
            case .opening, .buffering:
                self.buffering = !self.player.isPlaying
            case .error:
                self.buffering = false
                self.failed = true
            case .playing:
                self.buffering = false
                self.seekable = self.player.isSeekable
                if !self.didResume, self.startMs > 3000 {
                    self.player.time = VLCTime(int: self.startMs)
                    self.didResume = true
                }
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification!) {
        DispatchQueue.main.async {
            self.buffering = false
            self.playing = self.player.isPlaying
            self.position = Double(self.player.position)
            self.elapsed = self.player.time?.stringValue ?? "0:00"
            self.remaining = self.player.remainingTime?.stringValue ?? ""
            self.seekable = self.player.isSeekable
            self.onTick?(self.currentSeconds)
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

import SwiftUI
import AVKit
import AVFoundation
import XtreamKit

/// Player a schermo intero. AVPlayer riproduce HLS (.m3u8) nativamente.
/// Se `resumeKey` è valorizzato (film/episodio) salva e riprende la posizione.
struct PlayerView: View {
    let url: URL
    let title: String
    let live: Bool
    var resumeKey: String? = nil

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var observer: Any?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()

            if let player {
                VideoPlayer(player: player).ignoresSafeArea()
            } else {
                ProgressView().tint(.white)
            }

            Button {
                saveProgress()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline).padding(12)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(.top, 8).padding(.leading, 12)
            .foregroundStyle(.white)
        }
        .onAppear { start() }
        .onDisappear { saveProgress(); teardown() }
    }

    @MainActor private func start() {
        let p = XtreamPlayer.makePlayer(url: url)
        // Ripresa visione per i contenuti on-demand.
        if !live, let key = resumeKey {
            let secs = app.resumePosition(key)
            if secs > 5 { p.seek(to: CMTime(seconds: secs, preferredTimescale: 1)) }
            let st = app
            observer = p.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main
            ) { time in
                let s = time.seconds
                guard s.isFinite else { return }
                Task { @MainActor in st.setResume(key, seconds: s) }
            }
        }
        player = p
        p.play()
    }

    @MainActor private func saveProgress() {
        guard !live, let key = resumeKey, let p = player else { return }
        let s = p.currentTime().seconds
        if s.isFinite { app.setResume(key, seconds: s) }
    }

    @MainActor private func teardown() {
        if let o = observer { player?.removeTimeObserver(o); observer = nil }
        player?.pause()
        player = nil
    }
}

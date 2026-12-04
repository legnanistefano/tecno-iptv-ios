import SwiftUI

/// Player a schermo intero basato su VLC (vedi VLCPlayerView.swift).
/// `live == true` nasconde la barra di scorrimento. Per i contenuti on-demand
/// (`resumeKey` valorizzato) salva e riprende la posizione.
struct PlayerView: View {
    let url: URL
    let title: String
    let live: Bool
    var resumeKey: String? = nil

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vlc = VLCController()
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(controller: vlc).ignoresSafeArea()

            // Tocco sul video: mostra/nasconde i comandi.
            Color.clear.contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { toggleControls() }

            if vlc.buffering && !vlc.failed {
                ProgressView().tint(.white).scaleEffect(1.3)
            }

            if vlc.failed {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle).foregroundStyle(.orange)
                    Text("Impossibile riprodurre questo flusso.")
                        .foregroundStyle(.white)
                    if live {
                        Text("Prova a cambiare formato (HLS / MPEG-TS) in Impostazioni.")
                            .font(.caption).foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                }
                .padding()
            }

            if showControls { controls }
        }
        .statusBarHidden(true)
        .onAppear { startPlayback() }
        .onDisappear { teardown() }
    }

    private var controls: some View {
        VStack {
            HStack(alignment: .top) {
                Button { teardown(); dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline).padding(12)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 8)
                Text(title)
                    .font(.subheadline).lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .allowsHitTesting(false)
                Spacer(minLength: 8)
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 12).padding(.top, 8)

            Spacer()

            if !vlc.buffering && !vlc.failed {
                HStack(spacing: 40) {
                    if !live {
                        Button { vlc.skip(-10); scheduleHide() } label: { Image(systemName: "gobackward.10") }
                    }
                    Button { vlc.toggle(); scheduleHide() } label: {
                        Image(systemName: vlc.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 44))
                    }
                    if !live {
                        Button { vlc.skip(30); scheduleHide() } label: { Image(systemName: "goforward.30") }
                    }
                }
                .font(.title)
                .foregroundStyle(.white)
            }

            Spacer()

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
                .padding(.horizontal, 16).padding(.bottom, 20)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("DIRETTA").font(.caption2).bold().foregroundStyle(.white)
                }
                .padding(.bottom, 24)
                .allowsHitTesting(false)
            }
        }
        .background(
            LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
        .transition(.opacity)
    }

    @MainActor private func startPlayback() {
        VLCController.activateAudioSession()
        let a = app, lv = live, rk = resumeKey
        let start = (!lv && rk != nil) ? app.resumePosition(rk!) : 0
        vlc.onTick = { secs in
            guard !lv, let k = rk else { return }
            Task { @MainActor in a.setResume(k, seconds: secs) }
        }
        vlc.configure(url: url, startSeconds: start)
        vlc.play()
        scheduleHide()
    }

    @MainActor private func teardown() {
        hideTask?.cancel()
        if !live, let k = resumeKey {
            let s = vlc.currentSeconds
            if s > 5 { app.setResume(k, seconds: s) }
        }
        vlc.stop()
    }

    @MainActor private func toggleControls() {
        withAnimation { showControls.toggle() }
        if showControls { scheduleHide() }
    }

    @MainActor private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled {
                await MainActor.run { withAnimation { showControls = false } }
            }
        }
    }
}

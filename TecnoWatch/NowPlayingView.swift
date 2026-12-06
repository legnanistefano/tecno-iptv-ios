import SwiftUI

/// Telecomando "Ora in onda": play/pausa, precedente/successivo, volume e stop.
/// Agisce sul lettore aperto sull'iPhone; qui non si riproduce nulla.
struct NowPlayingView: View {
    @EnvironmentObject var conn: WatchConnector

    private var np: WatchNowPlaying { conn.nowPlaying }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if np.active {
                    header
                    transport
                    volume
                    Button(role: .destructive) { conn.stop() } label: {
                        Label("Stop", systemImage: "xmark.circle.fill")
                    }
                    .buttonStyle(.bordered)
                } else {
                    idleState
                }
            }
            .padding(.vertical, 6)
        }
        .navigationTitle("Telecomando")
    }

    private var header: some View {
        VStack(spacing: 2) {
            Text(np.live ? "IN ONDA" : "IN RIPRODUZIONE")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(np.live ? Color.red : Color.secondary)
            Text(np.title.isEmpty ? "—" : np.title)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }

    private var transport: some View {
        HStack(spacing: 14) {
            Button { conn.previous() } label: {
                Image(systemName: np.live ? "backward.end.fill" : "backward.fill")
            }
            .disabled(!np.canPrev)
            .opacity(np.canPrev ? 1 : 0.35)

            Button { conn.playPause() } label: {
                Image(systemName: np.playing ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 46, height: 46)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Circle())

            Button { conn.next() } label: {
                Image(systemName: np.live ? "forward.end.fill" : "forward.fill")
            }
            .disabled(!np.canNext)
            .opacity(np.canNext ? 1 : 0.35)
        }
        .font(.title3)
        .buttonStyle(.plain)
    }

    private var volume: some View {
        HStack(spacing: 10) {
            Button { conn.volumeDown() } label: {
                Image(systemName: "speaker.fill")
            }
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
            Button { conn.volumeUp() } label: {
                Image(systemName: "speaker.wave.3.fill")
            }
        }
        .font(.body)
        .buttonStyle(.bordered)
    }

    private var idleState: some View {
        VStack(spacing: 10) {
            Image(systemName: "play.slash").font(.title2).foregroundStyle(.secondary)
            Text("Niente in riproduzione")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Scegli un canale nella scheda accanto per avviarlo sull'iPhone.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}

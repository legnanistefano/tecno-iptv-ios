import SwiftUI
import XtreamKit

/// Mini-lettore flottante sopra la barra delle schede (vedi MiniPlayerCenter).
/// Visibile in tutte le schede finché il mini è attivo.
struct MiniPlayerOverlay: View {
    @ObservedObject var center: MiniPlayerCenter
    /// Altezza della barra in basso (tab bar di iOS: 49 pt), con un piccolo margine.
    var lift: CGFloat = 55

    var body: some View {
        ZStack(alignment: .bottom) {
            if let s = center.session {
                MiniPlayerCard(session: s, controller: s.controller, center: center)
                    // Una vista nuova per ogni sessione: la superficie video si sposta qui.
                    .id(s.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: center.session?.id)
        .padding(.bottom, lift)
        .ignoresSafeArea(.keyboard)
    }

    /// Schermo intero riaperto dal mini: adotta lo stesso lettore VLC (niente riapertura).
    static func restoredPlayer(_ s: MiniPlayerSession) -> some View {
        PlayerView(url: s.url, title: s.title, live: s.live, resumeKey: s.resumeKey,
                   channels: s.channels, channelIndex: s.channelIndex,
                   episodes: s.episodes, episodeIndex: s.episodeIndex,
                   adoptedPlayer: s.controller)
            .environment(\.playerSkin, s.skin)
    }
}

// >>> onda5-mini
/// Spazio in fondo alle schede mentre il mini-lettore è aperto: le ultime righe delle
/// liste (e i pulsanti in fondo ai dettagli) restano raggiungibili sopra la scheda.
private struct MiniPlayerInset: ViewModifier {
    @ObservedObject var center: MiniPlayerCenter

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if center.isActive {
                // Riquadro (81 pt di video + 16 di padding) più il margine sopra la tab bar.
                Color.clear
                    .frame(height: 104)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// Riserva in basso lo spazio del mini-lettore quando è aperto.
    func miniPlayerInset(_ center: MiniPlayerCenter) -> some View {
        modifier(MiniPlayerInset(center: center))
    }
}
// <<< onda5-mini

/// Riquadro del mini-lettore: video vivo 16:9, titolo, play/pausa e chiudi.
/// Tocco = schermo intero; trascina in giù = chiudi.
private struct MiniPlayerCard: View {
    let session: MiniPlayerSession
    @ObservedObject var controller: VLCController
    @ObservedObject var center: MiniPlayerCenter
    @EnvironmentObject var app: AppState
    @State private var dragY: CGFloat = 0

    var body: some View {
        HStack(spacing: 10) {
            video
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                subtitleView
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { controller.toggle() } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPaused ? "Riproduci" : "Pausa")

            Button { center.stop() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chiudi mini-lettore")
        }
        .foregroundStyle(.primary)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottom) { progressBar }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onTapGesture { center.expand() }
        .offset(y: max(0, dragY))
        .opacity(Double(1 - min(max(dragY, 0) / 200, 0.6)))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { v in dragY = v.translation.height }
                .onEnded { v in
                    if v.translation.height > 60 {
                        center.stop()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragY = 0 }
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Tocca per tornare a schermo intero")
        // VoiceOver: il contenitore non si attiva col doppio tocco, l'azione sì.
        .accessibilityAction(named: Text("Schermo intero")) { center.expand() }
    }

    private var isPaused: Bool {
        controller.livePaused || (!controller.playing && !controller.buffering)
    }

    private var video: some View {
        ZStack {
            Color.black
            VLCVideoSurface(controller: controller)
            if controller.audioOnly {
                // "Solo audio": il video non è decodificato, al suo posto un'icona.
                Color.black
                Image(systemName: "waveform")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            if controller.failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if controller.buffering {
                ProgressView().tint(.white)
            }
        }
        .frame(width: 144, height: 81)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .allowsHitTesting(false)
    }

    @ViewBuilder private var subtitleView: some View {
        if session.live {
            HStack(spacing: 5) {
                if controller.livePaused || controller.behindLive > 0 {
                    Text("IN DIFFERITA")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                } else {
                    Circle().fill(.red).frame(width: 6, height: 6)
                    Text("DIRETTA").font(.caption2.weight(.bold))
                }
                if let p = programTitle {
                    Text(p).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } else if controller.failed {
            Text("Errore di riproduzione").font(.caption2).foregroundStyle(.secondary)
        } else {
            Text(controller.remaining.isEmpty ? controller.elapsed : "\(controller.elapsed) · \(controller.remaining)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var programTitle: String? {
        guard session.channelIndex < session.channels.count else { return nil }
        return app.epg.current(for: session.channels[session.channelIndex].epgChannelId)?.title
    }

    @ViewBuilder private var progressBar: some View {
        if !session.live && controller.durationSeconds > 0 {
            GeometryReader { g in
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: g.size.width * CGFloat(min(max(controller.position, 0), 1)), height: 2)
            }
            .frame(height: 2)
            .padding(.horizontal, 14)
            .padding(.bottom, 1)
            .allowsHitTesting(false)
        }
    }
}

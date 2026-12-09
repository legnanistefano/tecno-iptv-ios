import SwiftUI
import Combine
import UIKit
import MobileVLCKit
import XtreamKit

// >>> onda5-social (file nuovo): anteprima dal vivo tenendo premuto un canale

/// Preferenza "Anteprima tenendo premuto" (Impostazioni › Live TV). Predefinita: accesa.
/// Il prefisso "player" la fa finire fra le impostazioni del backup.
enum ChannelPreviewPrefs {
    static let key = "playerPreviewOnHold"
}

/// Impostazioni › Live TV: interruttore dell'anteprima.
struct ChannelPreviewSettingsSection: View {
    @AppStorage(ChannelPreviewPrefs.key) private var previewOnHold = true

    var body: some View {
        Section {
            Toggle("Anteprima tenendo premuto", isOn: $previewOnHold)
        } header: {
            Text("Live TV")
        } footer: {
            Text("Tenendo premuto un canale nella lista (o nei risultati di Cerca) compare un'anteprima dal vivo, senza audio, con il programma in onda. Non vale per i canali bloccati dal controllo genitori."
                 + (AppState.current?.userInfo?.maxConnections == 1
                    ? " Il tuo abbonamento ammette una sola connessione: l'anteprima la occupa e, chiusa, il server la libera dopo qualche decina di secondi (aprire subito un altro canale può richiedere un'attesa)."
                    : ""))
        }
    }
}

/// Lettori delle anteprime aperte tenendo premuto un canale (menu contestuale).
///
/// - Ogni anteprima ha il SUO `VLCController`, muto, separato dal lettore principale.
/// - Alla chiusura del menu il lettore si ferma (con un attimo di ritardo: se l'utente ha
///   scelto "Guarda", lo schermo intero se lo prende prima e il flusso continua senza
///   chiudersi e riaprirsi, come fa il multischermo; il server Xtream rifiuta per qualche
///   secondo la riapertura dello stesso canale appena chiuso).
@MainActor
final class ChannelPreviewCenter: ObservableObject {

    private final class Entry {
        let token: UUID
        let streamId: String
        let ctl: VLCController
        var claimed = false
        var playingSub: AnyCancellable?
        var startTask: Task<Void, Never>?
        var stopTask: Task<Void, Never>?

        init(token: UUID, streamId: String, ctl: VLCController) {
            self.token = token
            self.streamId = streamId
            self.ctl = ctl
        }
    }

    private var entries: [UUID: Entry] = [:]

    /// Ritardo dell'arresto dopo la chiusura del menu (tempo per "Guarda" di prendersi il lettore).
    private let stopDelay: UInt64 = 800_000_000

    /// Apre (o ritrova) il lettore dell'anteprima `token` e avvia il canale, muto.
    func open(token: UUID, streamId: String, url: URL) -> VLCController {
        if let e = entries[token], !e.claimed {
            e.stopTask?.cancel(); e.stopTask = nil
            return e.ctl
        }
        let ctl = VLCController()
        let e = Entry(token: token, streamId: streamId, ctl: ctl)
        entries[token] = e

        // A ogni (ri)partenza: muto e formato "Adatta" (senza toccare il formato salvato).
        // Dopo il blocco di VLCController che pubblica `playing` (applica il formato salvato).
        e.playingSub = ctl.$playing
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak e] _ in
                guard let e, !e.claimed else { return }
                e.ctl.setMultiViewMuted(true)
                Task { @MainActor [weak e] in
                    guard let e, !e.claimed else { return }
                    e.ctl.setMultiViewMuted(true)
                    e.ctl.applyMultiViewFit()
                }
            }

        e.startTask = Task { @MainActor [weak self, weak e] in
            // Aspetta che la superficie video sia agganciata (al massimo ~1 s).
            var waited = 0
            while ctl.player.drawable == nil && waited < 20 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                waited += 1
            }
            guard !Task.isCancelled, let self, let e, self.entries[e.token] === e, !e.claimed else { return }
            e.startTask = nil
            ctl.configure(url: url, startSeconds: 0, live: true)
            ctl.setMultiViewMuted(true)
            ctl.play()
            ctl.setMultiViewMuted(true)
        }
        return ctl
    }

    /// La vista dell'anteprima è sparita (menu chiuso): ferma il lettore fra poco,
    /// a meno che "Guarda" se lo prenda o l'anteprima ricompaia.
    func release(token: UUID) {
        guard let e = entries[token], !e.claimed, e.stopTask == nil else { return }
        let delay = stopDelay
        e.stopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.finish(token: token)
        }
    }

    /// La vista dell'anteprima è tornata a schermo: niente arresto.
    func keepAlive(token: UUID) {
        guard let e = entries[token] else { return }
        e.stopTask?.cancel(); e.stopTask = nil
    }

    /// "Guarda" dal menu: consegna il lettore dell'anteprima allo schermo intero se sta
    /// riproducendo proprio quel canale (diretta sana). nil = apertura normale.
    func claim(streamId: String, url: URL) -> VLCController? {
        guard let e = entries.values.first(where: {
            !$0.claimed && $0.streamId == streamId && $0.ctl.canHandOver(url: url)
        }) else { return nil }
        e.claimed = true
        e.stopTask?.cancel(); e.stopTask = nil
        e.startTask?.cancel(); e.startTask = nil
        e.playingSub = nil
        entries[e.token] = nil
        return e.ctl
    }

    /// Ferma subito tutte le anteprime (es. "Apri nel multischermo").
    func stopAll() {
        for token in Array(entries.keys) { finish(token: token) }
    }

    private func finish(token: UUID) {
        guard let e = entries.removeValue(forKey: token) else { return }
        e.stopTask?.cancel(); e.stopTask = nil
        e.startTask?.cancel(); e.startTask = nil
        e.playingSub = nil
        e.ctl.stop()
    }
}

// MARK: - menu contestuale con anteprima

/// Menu contestuale di un canale: con l'anteprima dal vivo se `enabled`,
/// altrimenti il menu semplice (stesse voci).
struct ChannelPreviewMenu<MenuItems: View>: ViewModifier {
    let channel: XtreamLiveStream
    let app: AppState
    let center: ChannelPreviewCenter
    let enabled: Bool
    let menuItems: () -> MenuItems

    init(channel: XtreamLiveStream, app: AppState, center: ChannelPreviewCenter, enabled: Bool,
         @ViewBuilder menuItems: @escaping () -> MenuItems) {
        self.channel = channel
        self.app = app
        self.center = center
        self.enabled = enabled
        self.menuItems = menuItems
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu(menuItems: menuItems, preview: {
                ChannelPreviewCard(channel: channel, app: app, center: center)
            })
        } else {
            content.contextMenu(menuItems: menuItems)
        }
    }
}

extension View {
    /// Menu contestuale del canale con anteprima dal vivo (iOS 16: `contextMenu(menuItems:preview:)`).
    func channelPreviewMenu<MenuItems: View>(_ channel: XtreamLiveStream, app: AppState,
                                             center: ChannelPreviewCenter, enabled: Bool,
                                             @ViewBuilder menuItems: @escaping () -> MenuItems) -> some View {
        modifier(ChannelPreviewMenu(channel: channel, app: app, center: center, enabled: enabled,
                                    menuItems: menuItems))
    }
}

// MARK: - scheda dell'anteprima

/// Anteprima 16:9 (320×180) del canale, muta, con nome e programma in onda sotto.
struct ChannelPreviewCard: View {
    let channel: XtreamLiveStream
    let app: AppState
    let center: ChannelPreviewCenter

    @State private var token = UUID()
    @State private var vlc: VLCController?
    @State private var vpnBlocked = false
    @State private var noURL = false
    @State private var miniBusy = false     // onda5-fix: mini-lettore attivo, niente secondo flusso
    @State private var slotBusy = false     // una sola connessione, già usata da Chromecast o da un download

    private let width: CGFloat = 320
    private var height: CGFloat { width * 9 / 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color.black
                if let vlc {
                    PreviewVideoSurface(controller: vlc) { inWindow in
                        if inWindow { center.keepAlive(token: token) } else { center.release(token: token) }
                    }
                    .id(ObjectIdentifier(vlc))
                    PreviewStatusOverlay(vlc: vlc)
                } else {
                    Poster(url: channel.icon, width: 96, height: 96, corner: 14, contentMode: .fit)
                    if vpnBlocked || noURL || miniBusy || slotBusy {
                        VStack {
                            Spacer()
                            Label(slotBusy ? "Anteprima disattivata: una sola connessione"
                                  : miniBusy ? "Anteprima non disponibile con il mini-lettore attivo"
                                  : (vpnBlocked ? "Anteprima senza VPN non disponibile" : "Anteprima non disponibile"),
                                  systemImage: slotBusy ? "1.circle" : miniBusy ? "pip" : (vpnBlocked ? "lock.shield" : "tv.slash"))
                                .font(.caption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.black.opacity(0.6), in: Capsule())
                                .padding(.bottom, 8)
                        }
                    }
                }
                // Promemoria: l'anteprima è muta.
                VStack {
                    HStack {
                        Text("LIVE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 4))
                        Spacer()
                        Image(systemName: "speaker.slash.fill")
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Color.black.opacity(0.5), in: Circle())
                    }
                    Spacer()
                }
                .padding(8)
            }
            .frame(width: width, height: height)
            .clipped()

            info
                .padding(12)
                .frame(width: width, alignment: .leading)
        }
        .background(Color(.secondarySystemBackground))
        .onAppear { start() }
        .onDisappear { center.release(token: token) }
    }

    @ViewBuilder
    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(channel.name)
                .font(.headline)
                .lineLimit(1)
            if let p = app.epg.current(for: channel.epgChannelId, at: Date()) {
                Text(p.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text("\(Fmt.clock(p.start)) – \(Fmt.clock(p.stop))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView(value: p.progress(at: Date()))
                        .tint(.accentColor)
                }
            } else {
                Text("Diretta")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func start() {
        if let vlc {
            // Anteprima ricomparsa: stesso lettore se ancora vivo.
            center.keepAlive(token: token)
            if vlc.isRunning { return }
        }
        guard let url = app.client?.playbackURL(live: channel) else {
            noURL = true
            return
        }
        // >>> onda5-fix
        // Un flusso alla volta: con il mini-lettore attivo l'anteprima non apre un secondo flusso.
        if MiniPlayerCenter.shared.isActive {
            miniBusy = true
            return
        }
        // <<< onda5-fix
        // Una sola connessione già occupata da Chromecast o da un download: l'anteprima
        // riceverebbe 403 (e ruberebbe la connessione appena si libera).
        if app.userInfo?.maxConnections == 1
            && (CastManager.shared.isCasting || DownloadManager.shared.activeCount > 0) {
            slotBusy = true
            return
        }
        // Controllo VPN: senza VPN (se richiesta) niente flusso aperto dall'anteprima.
        if VPNMonitor.shared.needsGate(for: url) {
            vpnBlocked = true
            return
        }
        vlc = center.open(token: token, streamId: channel.streamId, url: url)
    }
}

/// Rotella durante il caricamento, avviso se il canale non parte.
private struct PreviewStatusOverlay: View {
    @ObservedObject var vlc: VLCController

    var body: some View {
        if vlc.failed {
            Label("Anteprima non disponibile", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.black.opacity(0.6), in: Capsule())
        } else if vlc.buffering || vlc.reconnecting {
            ProgressView()
                .tint(.white)
        }
    }
}

/// Contenitore UIKit della superficie VLC: segnala quando entra/esce dalla finestra
/// (più affidabile di onDisappear per le anteprime dei menu contestuali).
private final class PreviewHostView: UIView {
    var onWindowChange: ((Bool) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0.frame = bounds }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window != nil)
    }
}

private struct PreviewVideoSurface: UIViewRepresentable {
    let controller: VLCController
    let onWindowChange: (Bool) -> Void

    func makeUIView(context: Context) -> PreviewHostView {
        let v = PreviewHostView()
        v.backgroundColor = .black
        v.isUserInteractionEnabled = false
        v.onWindowChange = onWindowChange
        controller.attach(v)
        return v
    }

    func updateUIView(_ uiView: PreviewHostView, context: Context) {
        uiView.onWindowChange = onWindowChange
    }

    static func dismantleUIView(_ uiView: PreviewHostView, coordinator: ()) {
        uiView.onWindowChange = nil
    }
}

// <<< onda5-social

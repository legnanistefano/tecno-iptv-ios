import Foundation
import UIKit
import MediaPlayer

/// Schermata di blocco, Centro di Controllo e comandi delle cuffie per il lettore VLC.
///
/// VLC non pubblica nulla da solo: qui si compilano le informazioni "In riproduzione"
/// (titolo, diretta oppure durata/avanzamento, logo del canale) e si registrano i
/// comandi remoti (play/pausa, ±10 s, posizione, successivo/precedente).
///
/// Mentre è aperta la modalità AirPlay (AVPlayerViewController, che gestisce da sé
/// "In riproduzione") il player chiama `deactivate()` e si fa da parte.
///
/// Non è legata al main actor: i comandi arrivano da iOS sul thread principale e
/// le chiusure fornite dal player rientrano da sole sul main actor quando serve.
final class NowPlayingService {

    static let shared = NowPlayingService()

    /// Azioni del player. Quelle facoltative, se nil, restano disattivate.
    struct Commands {
        var play: () -> Void
        var pause: () -> Void
        var toggle: () -> Void
        /// Salto in secondi (positivi avanti, negativi indietro). Solo on-demand.
        var skip: ((Double) -> Void)? = nil
        /// Vai alla posizione (secondi). Solo on-demand.
        var seek: ((Double) -> Void)? = nil
        /// Diretta: canale successivo. Serie: episodio successivo.
        var next: (() -> Void)? = nil
        /// Diretta: canale precedente.
        var previous: (() -> Void)? = nil
    }

    private var commands: Commands?
    private var targets: [(command: MPRemoteCommand, token: Any)] = []
    private var artworkKey: String?
    private var artwork: MPMediaItemArtwork?

    private init() {}

    var isActive: Bool { commands != nil }

    /// Registra (o aggiorna) i comandi remoti per il contenuto attuale.
    func activate(_ c: Commands) {
        commands = c
        let cc = MPRemoteCommandCenter.shared()
        if targets.isEmpty { registerTargets(cc) }
        cc.playCommand.isEnabled = true
        cc.pauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.isEnabled = true
        cc.skipForwardCommand.preferredIntervals = [10]
        cc.skipBackwardCommand.preferredIntervals = [10]
        cc.skipForwardCommand.isEnabled = c.skip != nil
        cc.skipBackwardCommand.isEnabled = c.skip != nil
        cc.changePlaybackPositionCommand.isEnabled = c.seek != nil
        cc.nextTrackCommand.isEnabled = c.next != nil
        cc.previousTrackCommand.isEnabled = c.previous != nil
    }

    /// Toglie comandi e informazioni (chiusura del player o passaggio ad AirPlay).
    func deactivate() {
        commands = nil
        for t in targets { t.command.removeTarget(t.token) }
        targets = []
        let cc = MPRemoteCommandCenter.shared()
        cc.skipForwardCommand.isEnabled = false
        cc.skipBackwardCommand.isEnabled = false
        cc.changePlaybackPositionCommand.isEnabled = false
        cc.nextTrackCommand.isEnabled = false
        cc.previousTrackCommand.isEnabled = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        artworkKey = nil
        artwork = nil
        // >>> onda5-system: riproduzione ferma → via anche la Live Activity / Dynamic Island.
        LiveActivityManager.shared.end()
        // <<< onda5-system
    }

    /// Aggiorna le informazioni mostrate sulla schermata di blocco.
    /// Per i contenuti on-demand iOS fa avanzare da solo il tempo in base al `rate`.
    func update(title: String, subtitle: String?, live: Bool,
                elapsed: Double, duration: Double, playing: Bool, rate: Float,
                artworkURL: String?) {
        guard commands != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: live,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(live ? 1 : rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let subtitle, !subtitle.isEmpty { info[MPMediaItemPropertyArtist] = subtitle }
        if !live {
            if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, elapsed)
        }
        loadArtwork(artworkURL)
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - comandi remoti

    private func registerTargets(_ cc: MPRemoteCommandCenter) {
        add(cc.playCommand) { [weak self] _ in
            guard let c = self?.commands else { return .noActionableNowPlayingItem }
            c.play()
            return .success
        }
        add(cc.pauseCommand) { [weak self] _ in
            guard let c = self?.commands else { return .noActionableNowPlayingItem }
            c.pause()
            return .success
        }
        add(cc.togglePlayPauseCommand) { [weak self] _ in
            guard let c = self?.commands else { return .noActionableNowPlayingItem }
            c.toggle()
            return .success
        }
        add(cc.skipForwardCommand) { [weak self] event in
            guard let skip = self?.commands?.skip else { return .commandFailed }
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            skip(interval)
            return .success
        }
        add(cc.skipBackwardCommand) { [weak self] event in
            guard let skip = self?.commands?.skip else { return .commandFailed }
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            skip(-interval)
            return .success
        }
        add(cc.changePlaybackPositionCommand) { [weak self] event in
            guard let seek = self?.commands?.seek,
                  let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            seek(e.positionTime)
            return .success
        }
        add(cc.nextTrackCommand) { [weak self] _ in
            guard let next = self?.commands?.next else { return .commandFailed }
            next()
            return .success
        }
        add(cc.previousTrackCommand) { [weak self] _ in
            guard let previous = self?.commands?.previous else { return .commandFailed }
            previous()
            return .success
        }
    }

    private func add(_ command: MPRemoteCommand,
                     _ handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        let token = command.addTarget(handler: handler)
        targets.append((command: command, token: token))
    }

    // MARK: - immagine (logo del canale / locandina)

    private func loadArtwork(_ urlString: String?) {
        guard let s = urlString, !s.isEmpty else {
            artworkKey = nil
            artwork = nil
            return
        }
        guard s != artworkKey else { return }
        artworkKey = s
        artwork = nil
        guard let url = URL(string: s) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let service = self, service.artworkKey == s, service.commands != nil else { return }
                let art = NowPlayingService.makeArtwork(image)
                service.artwork = art
                if var info = MPNowPlayingInfoCenter.default().nowPlayingInfo {
                    info[MPMediaItemPropertyArtwork] = art
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                }
            }
        }.resume()
    }

    private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}

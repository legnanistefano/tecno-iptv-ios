#if canImport(AVFoundation)
import AVFoundation
import Foundation

/// Helper di riproduzione. Su iOS/tvOS `AVPlayer` riproduce HLS (.m3u8) in modo
/// nativo: per i canali live usa il formato `.m3u8`. I flussi MPEG-TS progressivi
/// (.ts) NON sono supportati da AVPlayer: se il tuo server offre solo .ts per il
/// live, servirebbe un player di terze parti (es. VLCKit / MobileVLCKit).
public enum XtreamPlayer {

    /// Crea un AVPlayer pronto per una URL di stream Xtream.
    /// `startSeconds` fa partire il VOD da un punto (riprendi la visione).
    public static func makePlayer(url: URL, startSeconds: Double? = nil) -> AVPlayer {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        if let s = startSeconds, s > 0 {
            player.seek(to: CMTime(seconds: s, preferredTimescale: 1))
        }
        return player
    }

    /// Configura la sessione audio per la riproduzione video (chiamala una volta all'avvio).
    #if os(iOS) || os(tvOS)
    public static func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // In caso di errore la riproduzione funziona comunque in molti casi.
        }
    }
    #endif
}
#endif

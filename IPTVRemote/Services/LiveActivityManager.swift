import Foundation
import ActivityKit
import XtreamKit

// >>> onda5-system
/// Live Activity / Dynamic Island del canale in diretta (vedi Shared/TecnoActivity.swift
/// e TecnoWidget/TecnoLiveActivity.swift).
///
/// - `playerUpdate(...)` lo chiama il lettore a ogni aggiornamento di "In riproduzione"
///   (circa una volta al secondo): l'attività si aggiorna solo quando cambia qualcosa
///   (canale, programma, pausa, registrazione, differita).
/// - `end()` lo chiama NowPlayingService.deactivate(): riproduzione ferma o passata
///   al lettore di sistema → l'attività sparisce subito.
///
/// Come NowPlayingService non è legato al main actor: si usa dal thread principale.
final class LiveActivityManager {

    static let shared = LiveActivityManager()

    /// Impostazione "Dynamic Island e schermata di blocco" (default acceso).
    static let enabledKey = "liveActivityEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Quello che si mostra (date arrotondate: niente aggiornamenti a ogni secondo).
    private struct Info: Equatable {
        var channelName: String
        var channelNumber: Int?
        var programTitle: String?
        var programStart: Date?
        var programEnd: Date?
        var paused: Bool
        var pausedProgress: Double?
        var recording: Bool
        var timeshifted: Bool
        var logoURL: String?
    }

    /// Activity<TecnoActivityAttributes> in corso (Any: il tipo esiste da iOS 16.1).
    private var activity: Any?
    private var lastInfo: Info?
    /// Ultimo tentativo di avvio fallito (es. app in background): si riprova dopo un po'.
    private var lastFailure: Date?
    private var cleanedUp = false
    // >>> onda5-fix
    /// Canale la cui attività è stata chiusa dall'utente: non si ricrea finché non
    /// cambia canale o la riproduzione si ferma.
    private var dismissedChannel: String?
    // <<< onda5-fix

    private init() {}

    // MARK: - dal lettore

    /// Stato del lettore. `live` falso (film, episodi): nessuna attività.
    func playerUpdate(live: Bool, channelName: String, channelNumber: Int?,
                      program: EPGProgram?, paused: Bool, recording: Bool,
                      behindLive: TimeInterval, logoURL: String?) {
        guard live, !channelName.isEmpty, Self.isEnabled else {
            if activity != nil || lastInfo != nil { end() }
            return
        }
        // In differita i tempi del programma si spostano del ritardo (al minuto).
        let behind = behindLive > 1 ? (behindLive / 60).rounded() * 60 : 0
        var start: Date? = nil
        var stop: Date? = nil
        var pausedProgress: Double? = nil
        if let p = program, p.stop > p.start {
            start = p.start.addingTimeInterval(behind)
            stop = p.stop.addingTimeInterval(behind)
            if paused {
                // Punto che si sta guardando: fermo finché dura la pausa.
                let watched = Date().addingTimeInterval(-max(0, behindLive))
                let f = watched.timeIntervalSince(p.start) / p.stop.timeIntervalSince(p.start)
                pausedProgress = (min(max(f, 0), 1) * 50).rounded() / 50
                // In pausa il ritardo cresce di continuo: date fisse sul programma.
                start = p.start
                stop = p.stop
            }
        }
        let info = Info(channelName: channelName, channelNumber: channelNumber,
                        programTitle: program?.title, programStart: start, programEnd: stop,
                        paused: paused, pausedProgress: pausedProgress, recording: recording,
                        timeshifted: behind > 0 && !paused, logoURL: logoURL)
        apply(info)
    }

    /// Il lettore passa tra schermo intero e mini-lettore e continua a suonare: il
    /// prossimo end() (da NowPlayingService.deactivate) non chiude l'attività, che
    /// verrà aggiornata da chi riprende il lettore. Da chiamare subito prima di deactivate().
    func keepThroughHandOff() {
        keepOnce = true
    }
    private var keepOnce = false

    /// Termina subito l'attività (riproduzione ferma).
    func end() {
        if keepOnce { keepOnce = false; return }
        dismissedChannel = nil      // onda5-fix
        lastInfo = nil
        activity = nil
        guard #available(iOS 16.1, *) else { return }
        let list = Activity<TecnoActivityAttributes>.activities
        guard !list.isEmpty else { return }
        Task {
            for a in list { await Self.endNow(a) }
        }
    }

    // >>> onda5-fix
    /// All'avvio dell'app: chiude le attività rimaste da un avvio precedente (app chiusa
    /// dal sistema o dall'utente mentre la diretta suonava, crash). Senza questo restano
    /// sulla schermata di blocco finché non parte un'altra diretta.
    func endOrphans() {
        guard activity == nil, !cleanedUp else { return }
        guard #available(iOS 16.1, *) else { return }
        cleanedUp = true
        let old = Activity<TecnoActivityAttributes>.activities
        guard !old.isEmpty else { return }
        Task { for a in old { await Self.endNow(a) } }
    }
    // <<< onda5-fix

    // MARK: - ActivityKit

    private func apply(_ info: Info) {
        guard #available(iOS 16.1, *) else { return }
        // >>> onda5-fix
        // Attività tolta dall'utente dalla schermata di blocco: niente richiesta nuova
        // per lo stesso canale (riapparirebbe al tick successivo).
        if let a = activity as? Activity<TecnoActivityAttributes>, a.activityState == .dismissed {
            dismissedChannel = lastInfo?.channelName ?? info.channelName
            activity = nil
        }
        if let d = dismissedChannel {
            if d == info.channelName { return }
            dismissedChannel = nil
        }
        // <<< onda5-fix
        if let a = activity as? Activity<TecnoActivityAttributes>,
           a.activityState != .ended, a.activityState != .dismissed {
            guard info != lastInfo else { return }
            lastInfo = info
            let state = Self.state(info)
            let stale = info.programEnd.map { $0.addingTimeInterval(15 * 60) }
            Task {
                if #available(iOS 16.2, *) {
                    await a.update(ActivityContent(state: state, staleDate: stale))
                } else {
                    await a.update(using: state)
                }
            }
            return
        }
        // Nessuna attività viva: se ne avvia una (solo con l'app in primo piano).
        activity = nil
        if let f = lastFailure, Date().timeIntervalSince(f) < 15 { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastFailure = Date()
            return
        }
        // Attività rimaste da un avvio precedente (app chiusa male): via.
        if !cleanedUp {
            cleanedUp = true
            let old = Activity<TecnoActivityAttributes>.activities
            if !old.isEmpty {
                Task { for a in old { await Self.endNow(a) } }
            }
        }
        let state = Self.state(info)
        do {
            let a: Activity<TecnoActivityAttributes>
            if #available(iOS 16.2, *) {
                let stale = info.programEnd.map { $0.addingTimeInterval(15 * 60) }
                a = try Activity<TecnoActivityAttributes>.request(
                    attributes: TecnoActivityAttributes(),
                    content: ActivityContent(state: state, staleDate: stale),
                    pushType: nil)
            } else {
                a = try Activity<TecnoActivityAttributes>.request(
                    attributes: TecnoActivityAttributes(),
                    contentState: state,
                    pushType: nil)
            }
            activity = a
            lastInfo = info
            lastFailure = nil
        } catch {
            lastInfo = nil
            lastFailure = Date()
        }
    }

    @available(iOS 16.1, *)
    private static func state(_ i: Info) -> TecnoActivityAttributes.ContentState {
        TecnoActivityAttributes.ContentState(
            channelName: i.channelName,
            channelNumber: i.channelNumber,
            programTitle: i.programTitle,
            programStart: i.programStart,
            programEnd: i.programEnd,
            paused: i.paused,
            pausedProgress: i.pausedProgress,
            recording: i.recording,
            timeshifted: i.timeshifted,
            logoURL: i.logoURL)
    }

    @available(iOS 16.1, *)
    private static func endNow(_ a: Activity<TecnoActivityAttributes>) async {
        if #available(iOS 16.2, *) {
            await a.end(nil, dismissalPolicy: .immediate)
        } else {
            await a.end(using: nil, dismissalPolicy: .immediate)
        }
    }
}
// <<< onda5-system

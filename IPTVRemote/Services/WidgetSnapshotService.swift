import Foundation
import Combine
import WidgetKit
import XtreamKit

// >>> onda5-system
/// Scrive nell'App Group la fotografia per i widget "Ora in onda"
/// (Shared/WidgetSnapshot.swift): preferiti (max 8; se mancano, i recenti) con i
/// programmi delle prossime 6 ore e l'ultimo canale visto. Poi ricarica i widget.
///
/// Si aggiorna quando cambiano preferiti, recenti, guida TV, catalogo o controllo
/// genitori, e all'uscita in background. Senza App Group non fa nulla.
@MainActor
final class WidgetSnapshotService {

    static let shared = WidgetSnapshotService()

    private weak var app: AppState?
    private var bag: Set<AnyCancellable> = []
    private var writeTask: Task<Void, Never>?
    /// Ultimo contenuto scritto (senza l'orario): niente ricariche inutili dei widget.
    private var lastWritten: WidgetSnapshot?

    private static let maxChannels = 8
    private static let horizon: TimeInterval = 6 * 3600
    private static let maxProgramsPerChannel = 12

    private init() {}

    func start(app: AppState) {
        guard self.app == nil else { return }
        self.app = app
        guard AppGroup.containerURL != nil else { return }
        let changes = Publishers.Merge4(
            app.$favorites.map { _ in () },
            app.$recentChannelIDs.map { _ in () },
            app.$catalogUpdated.map { _ in () },
            app.$parentalEnabled.map { _ in () }
        )
        changes
            .merge(with: app.$epg.map { _ in () })
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.scheduleWrite() }
            }
            .store(in: &bag)
    }

    /// Aggiorna adesso (uscita in background).
    func writeNow() {
        scheduleWrite()
    }

    private func scheduleWrite() {
        guard let app, AppGroup.containerURL != nil else { return }
        writeTask?.cancel()
        writeTask = Task { @MainActor [weak self] in
            await self?.write(app)
        }
    }

    private func write(_ app: AppState) async {
        guard app.account != nil else {
            // Nessun account: i widget tornano alle scorciatoie fisse.
            if lastWritten != nil || WidgetSnapshot.load() != nil {
                WidgetSnapshot.remove()
                lastWritten = nil
                WidgetCenter.shared.reloadAllTimelines()
            }
            return
        }
        guard let catalog = try? await app.live(), !Task.isCancelled else { return }

        // Controllo genitori: sui widget (visibili a schermo bloccato) mai le categorie
        // per adulti finché il blocco è attivo, anche se sbloccate nell'app.
        let blocked: Set<String> = app.parentalEnabled
            ? Set(catalog.cats.filter { app.isAdultCategory($0) }.map { $0.id })
            : []
        let allowed = catalog.items.filter { !blocked.contains($0.categoryId ?? "") }
        var byID: [String: XtreamLiveStream] = [:]
        for ch in allowed where byID[ch.streamId] == nil { byID[ch.streamId] = ch }

        var picked = allowed.filter { app.isFavorite("live", $0.streamId) }
        var source = "preferiti"
        if picked.isEmpty {
            picked = app.recentChannelIDs.compactMap { byID[$0] }
            source = "recenti"
        }
        picked = Array(picked.prefix(Self.maxChannels))

        let now = Date()
        let epg = app.epg
        let channels = picked.map { Self.channel($0, epg: epg, now: now) }

        var lastChannel: WidgetSnapshot.Channel? = nil
        var lastIDs: [String] = []
        if let l = UserDefaults.standard.string(forKey: "lastLiveChannel"), !l.isEmpty { lastIDs.append(l) }
        lastIDs.append(contentsOf: app.recentChannelIDs)
        if let ch = lastIDs.lazy.compactMap({ byID[$0] }).first {
            lastChannel = Self.channel(ch, epg: epg, now: now)
        }

        let snap = WidgetSnapshot(generatedAt: now, source: source, channels: channels, lastChannel: lastChannel)
        var comparable = snap
        comparable.generatedAt = lastWritten?.generatedAt ?? now
        if let last = lastWritten, last == comparable { return }
        guard snap.save() else { return }
        lastWritten = snap
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func channel(_ ch: XtreamLiveStream, epg: EPGIndex, now: Date) -> WidgetSnapshot.Channel {
        let progs = epg.programsInWindow(for: ch.epgChannelId, from: now, to: now.addingTimeInterval(horizon))
            .prefix(maxProgramsPerChannel)
            .map { WidgetSnapshot.Program(title: $0.title, start: $0.start, end: $0.stop) }
        return WidgetSnapshot.Channel(streamID: ch.streamId, name: ch.name, number: ch.number,
                                      programs: Array(progs))
    }
}
// <<< onda5-system

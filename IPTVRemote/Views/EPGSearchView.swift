import SwiftUI
import XtreamKit

/// Cerca nella guida: programmi per titolo su tutti i canali della guida (già filtrati
/// da controllo genitori e categorie nascoste), divisi in "Ora in onda", "Più tardi"
/// e "Già trasmessi". Ricerca senza distinzione di maiuscole e accenti, fatta fuori
/// dal thread principale (le guide possono avere centinaia di migliaia di programmi).
struct EPGSearchView: View {
    @EnvironmentObject var app: AppState
    let channels: [XtreamLiveStream]
    let onPlay: (XtreamLiveStream) -> Void

    @State private var query = ""
    @State private var results: [GuidePick] = []
    @State private var searchedQuery = ""
    @State private var searching = false
    @State private var token = UUID()
    /// Indice dei titoli, ricostruito solo quando cambiano guida o canali.
    @State private var index: EPGSearchIndex?
    @State private var indexKey = ""
    @State private var pick: GuidePick?
    @State private var catchup: GuideCatchupLaunch?
    @State private var reminderDenied = false
    @ObservedObject private var reminders = ReminderManager.shared

    /// Risultati mostrati al massimo per sezione.
    private let sectionLimit = 150

    private struct SearchKey: Equatable {
        let query: String
        let built: Date
        let channels: Int
    }

    private var channelsKey: String {
        "\(app.epg.builtAt.timeIntervalSince1970)|\(channels.count)|\(channels.first?.streamId ?? "")"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            content(now: ctx.date)
        }
        .navigationTitle("Cerca nella guida")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Titolo del programma")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) { ReminderLeadMenu() }
        }
        // Attesa breve dopo l'ultima lettera (debounce); una nuova lettera annulla la ricerca in corso.
        .task(id: SearchKey(query: query, built: app.epg.builtAt, channels: channels.count)) {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await runSearch(query)
        }
        .task { app.ensureEPG() }
        .onAppear { reminders.pruneExpired() }
        .guideProgramHost(pick: $pick, catchup: $catchup, onPlay: onPlay)
        .reminderDeniedAlert($reminderDenied)
    }

    // MARK: - contenuto

    @ViewBuilder
    private func content(now: Date) -> some View {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if app.epg.isEmpty {
            if app.epgLoading {
                StatusView(message: "Scarico la guida TV…", loading: true)
            } else {
                StatusView(message: "Guida TV non disponibile.")
            }
        } else if q.count < 2 {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
                Text("Cerca un programma nella guida: film, partite, telegiornali…")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            if searching || searchedQuery != q {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Cerco…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                StatusView(message: "Nessun programma trovato per “\(q)”.")
            }
        } else {
            resultsList(now: now)
        }
    }

    private func resultsList(now: Date) -> some View {
        let onAir = results.filter { $0.program.start <= now && $0.program.stop > now }
        let later = results.filter { $0.program.start > now }
        // Già trasmessi: i più recenti in alto.
        let past = results.filter { $0.program.stop <= now }.reversed().map { $0 }
        return List {
            if !onAir.isEmpty {
                Section {
                    ForEach(onAir.prefix(sectionLimit)) { r in resultRow(r, now: now) }
                } header: {
                    sectionHeader("Ora in onda", count: onAir.count)
                }
            }
            if !later.isEmpty {
                Section {
                    ForEach(later.prefix(sectionLimit)) { r in resultRow(r, now: now) }
                } header: {
                    sectionHeader("Più tardi", count: later.count)
                }
            }
            if !past.isEmpty {
                Section {
                    ForEach(past.prefix(sectionLimit)) { r in resultRow(r, now: now) }
                } header: {
                    sectionHeader("Già trasmessi", count: past.count)
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(count > sectionLimit ? "primi \(sectionLimit) di \(count)" : "\(count)")
                .foregroundStyle(.secondary)
        }
    }

    private func resultRow(_ r: GuidePick, now: Date) -> some View {
        let p = r.program, ch = r.channel
        let timing = GuideTiming(p, now: now)
        let canReplay = timing == .past && GuideActions.canCatchup(ch, p, app: app, now: now)
        return HStack(spacing: 12) {
            Poster(url: ch.icon, width: 42, height: 42, corner: 8, contentMode: .fit)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("\(ch.name) · \(GuideActions.whenLabel(p, now: now))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if timing == .onAir {
                    ProgressView(value: p.progress(at: now))
                        .tint(.accentColor)
                        .scaleEffect(x: 1, y: 0.6, anchor: .center)
                }
            }
            Spacer(minLength: 0)
            switch timing {
            case .onAir:
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
            case .future:
                let on = reminders.isScheduled(scope: app.listScope, streamId: ch.streamId, start: p.start)
                Button {
                    GuideActions.toggleReminder(ch, p, app: app) { reminderDenied = true }
                } label: {
                    Image(systemName: on ? "bell.fill" : "bell")
                        .font(.title3)
                        .foregroundStyle(on ? Color.yellow : Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(on ? "Annulla promemoria" : "Ricordamelo")
            case .past:
                if canReplay {
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.title2).foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Riguarda")
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            GuideActions.handleTap(r, app: app, onPlay: onPlay,
                                   showDetails: { pick = $0 },
                                   playCatchup: { catchup = $0 })
        }
        .contextMenu {
            Button { pick = r } label: { Label("Dettagli programma", systemImage: "info.circle") }
            if timing == .onAir {
                Button { onPlay(ch) } label: { Label("Guarda in diretta", systemImage: "play.fill") }
            }
            if timing != .future, GuideActions.canCatchup(ch, p, app: app, now: now) {
                Button { startCatchup(ch, p) } label: {
                    Label(timing == .past ? "Riguarda" : "Riguarda dall'inizio",
                          systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    private func startCatchup(_ ch: XtreamLiveStream, _ p: EPGProgram) {
        Task { @MainActor in
            if let l = await GuideActions.catchup(ch, p, app: app) { catchup = l }
        }
    }

    // MARK: - ricerca

    private func runSearch(_ raw: String) async {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, !app.epg.isEmpty else {
            results = []
            searchedQuery = q
            return
        }
        let mine = UUID()
        token = mine
        searching = true
        let idx = await searchIndex()
        let list = channels
        let found = await Task.detached(priority: .userInitiated) { () -> [GuidePickData] in
            // Un canale per id della guida (le versioni HD/SD condividono la guida):
            // si preferisce quello con l'archivio, per poter riguardare.
            var byEPG: [String: XtreamLiveStream] = [:]
            for ch in list {
                guard let id = ch.epgChannelId?.lowercased(), !id.isEmpty else { continue }
                if let old = byEPG[id], old.tvArchive || !ch.tvArchive { continue }
                byEPG[id] = ch
            }
            return idx.search(q).compactMap { p in
                byEPG[p.channelId].map { GuidePickData(channel: $0, program: p) }
            }
        }.value
        guard token == mine, !Task.isCancelled else {
            if token == mine { searching = false }
            return
        }
        results = found.map { GuidePick(channel: $0.channel, program: $0.program) }
        searchedQuery = q
        searching = false
    }

    /// Indice dei titoli per i canali della guida (costruito fuori dal thread principale).
    private func searchIndex() async -> EPGSearchIndex {
        let key = channelsKey
        if let index, indexKey == key { return index }
        let epg = app.epg
        let ids = Set(channels.compactMap { $0.epgChannelId?.lowercased() }.filter { !$0.isEmpty })
        let built = await Task.detached(priority: .userInitiated) {
            EPGSearchIndex(index: epg, channelIds: ids)
        }.value
        index = built
        indexKey = key
        return built
    }
}

/// Risultato calcolato fuori dal thread principale (canale + programma).
private struct GuidePickData: Sendable {
    let channel: XtreamLiveStream
    let program: EPGProgram
}

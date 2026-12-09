import SwiftUI
import XtreamKit

/// Guida TV "a colpo d'occhio": per ogni canale il programma all'ora scelta
/// (Adesso, tra 1 ora, prima serata, domani, ma anche 1-3 ore fa per riguardarlo).
/// In alto si passa alla vista a griglia (canali in righe, orari in orizzontale,
/// vedi GuideGridView) e alla ricerca nella guida (EPGSearchView).
struct GuideView: View {
    @EnvironmentObject var app: AppState
    let channels: [XtreamLiveStream]
    let onPlay: (XtreamLiveStream) -> Void

    @State private var slot: Slot = .now
    @State private var detail: XtreamLiveStream?
    @State private var reminderDenied = false
    /// Programma scelto (scheda dettagli con guarda / riguarda / promemoria).
    @State private var pick: GuidePick?
    /// Catch-up in riproduzione.
    @State private var catchup: GuideCatchupLaunch?
    /// Vista scelta: elenco o griglia (ricordata).
    @AppStorage("guideGridMode") private var gridMode = false
    @ObservedObject private var reminders = ReminderManager.shared

    enum Slot: Hashable, CaseIterable {
        case minus3, minus1, now, plus1, plus2, evening, late, tomorrowEvening
        var label: String {
            switch self {
            case .minus3: return "3 ore fa"
            case .minus1: return "1 ora fa"
            case .now: return "Adesso"
            case .plus1: return "Tra 1 ora"
            case .plus2: return "Tra 2 ore"
            case .evening: return "Prima serata"
            case .late: return "Seconda serata"
            case .tomorrowEvening: return "Domani sera"
            }
        }
        /// Fascia nel passato: i programmi già finiti si possono riguardare (catch-up).
        var isPast: Bool { self == .minus3 || self == .minus1 }
        func date(from now: Date) -> Date {
            let cal = Calendar.current
            func at(_ h: Int, _ m: Int, dayOffset: Int = 0) -> Date {
                let base = cal.date(byAdding: .day, value: dayOffset, to: now) ?? now
                return cal.date(bySettingHour: h, minute: m, second: 0, of: base) ?? now
            }
            switch self {
            case .minus3: return now.addingTimeInterval(-3 * 3600)
            case .minus1: return now.addingTimeInterval(-3600)
            case .now: return now
            case .plus1: return now.addingTimeInterval(3600)
            case .plus2: return now.addingTimeInterval(7200)
            case .evening: return max(at(21, 15), now)
            case .late: return max(at(23, 15), now)
            case .tomorrowEvening: return at(21, 15, dayOffset: 1)
            }
        }
    }

    private var withGuide: [XtreamLiveStream] {
        channels.filter { !app.epg.programs(for: $0.epgChannelId).isEmpty }
    }

    var body: some View {
        Group {
            if gridMode {
                gridBody
            } else {
                listBody
            }
        }
        .navigationTitle("Guida TV")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Vista", selection: $gridMode) {
                    Text("Elenco").tag(false)
                    Text("Griglia").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
                .accessibilityLabel("Vista della guida")
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                NavigationLink {
                    EPGSearchView(channels: channels, onPlay: onPlay)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("Cerca nella guida")
                ReminderLeadMenu()
                if app.epgLoading {
                    ProgressView()
                } else {
                    Button { app.ensureEPG(force: true) } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Aggiorna guida")
                }
            }
        }
        .sheet(item: $detail) { ch in ChannelSheet(channel: ch) }
        .guideProgramHost(pick: $pick, catchup: $catchup, onPlay: onPlay)
        // Tocco su un promemoria: chiudi la scheda canale, Live TV deve poter aprire il player.
        .onReceive(app.$pendingLiveStreamID) { id in if id != nil { detail = nil } }
        // Link tecno://tab/… o ricerca (widget, Siri): chiudi la scheda canale.
        .onReceive(app.$pendingTab) { t in if t != nil { detail = nil } }
        .onReceive(app.$pendingSearch) { q in if q != nil { detail = nil } }
        .task { app.ensureEPG() }
        .onAppear { reminders.pruneExpired() }
        .reminderDeniedAlert($reminderDenied)
    }

    // MARK: - griglia

    @ViewBuilder
    private var gridBody: some View {
        let list = withGuide
        if app.epgLoading && app.epg.isEmpty {
            StatusView(message: "Scarico la guida TV…", loading: true)
        } else if list.isEmpty {
            StatusView(message: "Guida TV non disponibile per questi canali.")
        } else {
            GuideGridView(channels: list,
                          onPlay: onPlay,
                          onSelect: { p in
                              GuideActions.handleTap(p, app: app, onPlay: onPlay,
                                                     showDetails: { pick = $0 },
                                                     playCatchup: { catchup = $0 })
                          },
                          onDetails: { p in pick = p },
                          onChannel: { ch in detail = ch })
        }
    }

    // MARK: - elenco

    private var listBody: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let when = slot.date(from: ctx.date)
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Slot.allCases, id: \.self) { s in
                                Text(s.label)
                                    .font(.subheadline)
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(s == slot ? Color.accentColor : Color.secondary.opacity(0.18))
                                    .foregroundStyle(s == slot ? Color.white : Color.primary)
                                    .clipShape(Capsule())
                                    .onTapGesture { slot = s }
                                    .accessibilityAddTraits(s == slot ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
                                    .id(s)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                    }
                    // Le fasce passate stanno a sinistra: si parte mostrando "Adesso".
                    .onAppear { proxy.scrollTo(slot, anchor: UnitPoint(x: 0.2, y: 0.5)) }
                }
                if app.epgLoading && app.epg.isEmpty {
                    StatusView(message: "Scarico la guida TV…", loading: true)
                } else if withGuide.isEmpty {
                    StatusView(message: "Guida TV non disponibile per questi canali.")
                } else {
                    List(withGuide) { ch in
                        guideRow(ch, at: when, now: ctx.date)
                            .contentShape(Rectangle())
                            .onTapGesture { rowTap(ch, at: when, now: Date()) }
                            .contextMenu { rowMenu(ch, at: when, now: ctx.date) }
                    }
                    .listStyle(.plain)
                }
            }
        }
    }

    /// Tocco su una riga: Adesso = diretta; programma passato su canale con archivio =
    /// catch-up; programma ancora in onda (fasce passate) = diretta; altrimenti scheda canale.
    private func rowTap(_ ch: XtreamLiveStream, at when: Date, now: Date) {
        if slot == .now { onPlay(ch); return }
        let p = app.epg.current(for: ch.epgChannelId, at: when)
        if let p, p.stop <= now, GuideActions.canCatchup(ch, p, app: app, now: now) {
            playCatchup(ch, p)
        } else if let p, p.start <= now, p.stop > now {
            onPlay(ch)
        } else {
            detail = ch
        }
    }

    // Menu contestuale: guarda, riguarda, guida del canale, promemoria (programma mostrato e successivo).
    @ViewBuilder
    private func rowMenu(_ ch: XtreamLiveStream, at when: Date, now: Date) -> some View {
        let p = app.epg.current(for: ch.epgChannelId, at: when)
        let next = app.epg.next(for: ch.epgChannelId, at: when)
        // Programma precedente a quello mostrato (per "Riguarda" dalla fascia Adesso).
        let prev = app.epg.current(for: ch.epgChannelId, at: (p?.start ?? when).addingTimeInterval(-60))
        if slot == .now || slot.isPast {
            Button { onPlay(ch) } label: { Label("Guarda in diretta", systemImage: "play.fill") }
        }
        if let p, p.start < now, GuideActions.canCatchup(ch, p, app: app, now: now) {
            Button { playCatchup(ch, p) } label: {
                Label(p.stop <= now ? "Riguarda: \(p.title)" : "Riguarda dall'inizio",
                      systemImage: "arrow.counterclockwise")
            }
        }
        if let prev, prev.id != p?.id, prev.stop <= now, GuideActions.canCatchup(ch, prev, app: app, now: now) {
            Button { playCatchup(ch, prev) } label: {
                Label("Riguarda: \(Fmt.clock(prev.start)) \(prev.title)", systemImage: "arrow.counterclockwise")
            }
        }
        if let p {
            Button { pick = GuidePick(channel: ch, program: p) } label: {
                Label("Dettagli programma", systemImage: "info.circle")
            }
        }
        Button { detail = ch } label: {
            Label(ch.tvArchive ? "Guida e catchup" : "Guida TV", systemImage: "list.bullet.rectangle")
        }
        if let p, p.start > now {
            reminderMenuButton(ch, p, prefix: "")
        }
        if let next, next.start > now, next.id != p?.id {
            reminderMenuButton(ch, next, prefix: "\(Fmt.clock(next.start)) \(next.title)")
        }
    }

    @ViewBuilder
    private func reminderMenuButton(_ ch: XtreamLiveStream, _ p: EPGProgram, prefix: String) -> some View {
        let suffix = prefix.isEmpty ? "" : ": " + prefix
        if reminders.isScheduled(scope: app.listScope, streamId: ch.streamId, start: p.start) {
            Button { toggleReminder(ch, p) } label: {
                Label("Annulla promemoria" + suffix, systemImage: "bell.slash")
            }
        } else {
            Button { toggleReminder(ch, p) } label: {
                Label("Ricordamelo" + suffix, systemImage: "bell")
            }
        }
    }

    private func toggleReminder(_ ch: XtreamLiveStream, _ p: EPGProgram) {
        GuideActions.toggleReminder(ch, p, app: app) { reminderDenied = true }
    }

    private func playCatchup(_ ch: XtreamLiveStream, _ p: EPGProgram) {
        Task { @MainActor in
            if let l = await GuideActions.catchup(ch, p, app: app) { catchup = l }
        }
    }

    private func guideRow(_ ch: XtreamLiveStream, at when: Date, now: Date) -> some View {
        let p = app.epg.current(for: ch.epgChannelId, at: when)
        let onAir = p.map { $0.start <= now && $0.stop > now } ?? false
        let canReplay = p.map { $0.stop <= now && GuideActions.canCatchup(ch, $0, app: app, now: now) } ?? false
        return HStack(spacing: 12) {
            Poster(url: ch.icon, width: 46, height: 46, corner: 8, contentMode: .fit)
            VStack(alignment: .leading, spacing: 3) {
                Text(ch.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let p {
                    Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(Fmt.clock(p.start)) – \(Fmt.clock(p.stop))")
                        .font(.caption2).foregroundStyle(.secondary)
                    if onAir {
                        ProgressView(value: p.progress(at: now))
                            .tint(.accentColor)
                            .scaleEffect(x: 1, y: 0.6, anchor: .center)
                    }
                } else {
                    Text("Nessuna informazione").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let p, p.start > now {
                // Programma futuro: campanella "Ricordamelo" / "Annulla promemoria".
                let on = reminders.isScheduled(scope: app.listScope, streamId: ch.streamId, start: p.start)
                Button { toggleReminder(ch, p) } label: {
                    Image(systemName: on ? "bell.fill" : "bell")
                        .font(.title3)
                        .foregroundStyle(on ? Color.yellow : Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(on ? "Annulla promemoria" : "Ricordamelo")
            } else if let p, canReplay {
                // Programma già finito su un canale con archivio: "Riguarda" (catch-up).
                Button { playCatchup(ch, p) } label: {
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Riguarda \(p.title)")
            } else if slot == .now || onAir {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Azioni comuni della guida (elenco, griglia, ricerca)

/// Un programma della guida con il suo canale.
struct GuidePick: Identifiable {
    let channel: XtreamLiveStream
    let program: EPGProgram
    var id: String { channel.streamId + "|" + program.id }
}

/// Programma passato da riprodurre in catch-up.
struct GuideCatchupLaunch: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}

/// Momento di un programma rispetto ad adesso.
enum GuideTiming {
    case past, onAir, future

    init(_ p: EPGProgram, now: Date) {
        if p.stop <= now {
            self = .past
        } else if p.start <= now {
            self = .onAir
        } else {
            self = .future
        }
    }
}

@MainActor
enum GuideActions {

    /// Catch-up possibile: canale con archivio (non liste M3U), programma già iniziato
    /// ed entro i giorni di archivio del canale.
    static func canCatchup(_ ch: XtreamLiveStream, _ p: EPGProgram, app: AppState, now: Date) -> Bool {
        guard ch.tvArchive, !app.isM3U, p.start < now else { return false }
        if ch.tvArchiveDuration > 0,
           p.start < now.addingTimeInterval(-Double(ch.tvArchiveDuration) * 86400) { return false }
        return true
    }

    /// URL di catch-up dall'inizio del programma, per tutta la sua durata.
    static func catchup(_ ch: XtreamLiveStream, _ p: EPGProgram, app: AppState) async -> GuideCatchupLaunch? {
        guard let c = app.client else { return nil }
        let mins = max(1, Int(p.stop.timeIntervalSince(p.start) / 60))
        guard let url = await c.catchupURL(streamId: ch.streamId, start: p.start, durationMinutes: mins) else {
            return nil
        }
        return GuideCatchupLaunch(url: url, title: p.title)
    }

    /// Tocco su un programma: in onda = diretta; futuro = scheda con promemoria;
    /// passato con archivio = catch-up; passato senza archivio = solo dettagli.
    static func handleTap(_ pick: GuidePick, app: AppState,
                          onPlay: (XtreamLiveStream) -> Void,
                          showDetails: @escaping (GuidePick) -> Void,
                          playCatchup: @escaping (GuideCatchupLaunch) -> Void) {
        let now = Date()
        switch GuideTiming(pick.program, now: now) {
        case .onAir:
            onPlay(pick.channel)
        case .future:
            showDetails(pick)
        case .past:
            if canCatchup(pick.channel, pick.program, app: app, now: now) {
                Task { @MainActor in
                    if let l = await catchup(pick.channel, pick.program, app: app) {
                        playCatchup(l)
                    } else {
                        showDetails(pick)
                    }
                }
            } else {
                showDetails(pick)
            }
        }
    }

    /// Aggiunge o toglie il promemoria; `denied` se le notifiche sono negate.
    static func toggleReminder(_ ch: XtreamLiveStream, _ p: EPGProgram, app: AppState,
                               denied: @escaping () -> Void) {
        let scope = app.listScope
        let streamId = ch.streamId, name = ch.name
        let title = p.title, start = p.start
        Task { @MainActor in
            let ok = await ReminderManager.shared.toggle(scope: scope, streamId: streamId, channelName: name,
                                                         title: title, start: start)
            if !ok { denied() }
        }
    }

    /// "Oggi", "Domani", "Ieri" oppure "sab 6 dic".
    static func dayLabel(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return "Oggi" }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: t) { return "Domani" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return "Ieri" }
        return dayFormatter.string(from: d)
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "EEE d MMM"
        return f
    }()

    /// "Oggi 21:15 – 22:30".
    static func whenLabel(_ p: EPGProgram, now: Date = Date()) -> String {
        "\(dayLabel(p.start, now: now)) \(Fmt.clock(p.start)) – \(Fmt.clock(p.stop))"
    }
}

// MARK: - Scheda programma e presentazioni comuni

extension View {
    /// Scheda dettagli del programma scelto e player del catch-up (guida, griglia, ricerca).
    func guideProgramHost(pick: Binding<GuidePick?>, catchup: Binding<GuideCatchupLaunch?>,
                          onPlay: @escaping (XtreamLiveStream) -> Void) -> some View {
        modifier(GuideProgramHost(pick: pick, catchup: catchup, onPlay: onPlay))
    }
}

struct GuideProgramHost: ViewModifier {
    @EnvironmentObject var app: AppState
    @Binding var pick: GuidePick?
    @Binding var catchup: GuideCatchupLaunch?
    let onPlay: (XtreamLiveStream) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $pick) { p in
                GuideProgramSheet(pick: p) { ch in
                    // Prima si chiude la scheda, poi Live TV apre il player.
                    pick = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        onPlay(ch)
                    }
                }
                .environmentObject(app)
            }
            .fullScreenCover(item: $catchup) { l in
                PlayerView(url: l.url, title: l.title, live: false)
            }
            // Tocco su un promemoria: chiudi la scheda (il player si chiude da solo).
            .onReceive(app.$pendingLiveStreamID) { id in if id != nil { pick = nil } }
    }
}

/// Scheda piccola con i dettagli di un programma e l'azione adatta:
/// in onda = guarda (o riguarda dall'inizio), futuro = promemoria, passato = riguarda.
struct GuideProgramSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let pick: GuidePick
    let onWatch: (XtreamLiveStream) -> Void

    @State private var catchup: GuideCatchupLaunch?
    @State private var reminderDenied = false
    @State private var starting = false
    @ObservedObject private var reminders = ReminderManager.shared

    private var ch: XtreamLiveStream { pick.channel }
    private var p: EPGProgram { pick.program }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                ScrollView {
                    content(now: ctx.date)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .navigationTitle("Programma")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ReminderLeadMenu() }
            }
            .fullScreenCover(item: $catchup) { l in
                PlayerView(url: l.url, title: l.title, live: false)
            }
        }
        .presentationDetents([.medium, .large])
        .reminderDeniedAlert($reminderDenied)
        .onAppear { reminders.pruneExpired() }
        // Tocco su un promemoria: chiudi la scheda.
        .onReceive(app.$pendingLiveStreamID) { id in if id != nil { dismiss() } }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let timing = GuideTiming(p, now: now)
        let canReplay = GuideActions.canCatchup(ch, p, app: app, now: now)
        let on = reminders.isScheduled(scope: app.listScope, streamId: ch.streamId, start: p.start)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Poster(url: ch.icon, width: 44, height: 44, corner: 8, contentMode: .fit)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ch.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text(GuideActions.whenLabel(p, now: now)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(p.title).font(.title3.weight(.bold))

            switch timing {
            case .onAir:
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: p.progress(at: now)).tint(.accentColor)
                    Text("In onda · finisce alle \(Fmt.clock(p.stop))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    dismiss()
                    onWatch(ch)
                } label: {
                    Label("Guarda in diretta", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                if canReplay { replayButton(title: "Riguarda dall'inizio") }
            case .future:
                Text(startsIn(now: now)).font(.caption).foregroundStyle(.secondary)
                Button {
                    GuideActions.toggleReminder(ch, p, app: app) { reminderDenied = true }
                } label: {
                    Label(on ? "Annulla promemoria" : "Ricordamelo",
                          systemImage: on ? "bell.slash" : "bell")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(on ? Color.gray : Color.accentColor)
            case .past:
                if canReplay {
                    replayButton(title: "Riguarda")
                } else {
                    Text(ch.tvArchive && !app.isM3U
                         ? "Programma già trasmesso, fuori dall'archivio del canale."
                         : "Programma già trasmesso: questo canale non ha l'archivio (catch-up).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if !p.desc.isEmpty {
                Text(p.desc).font(.body).foregroundStyle(.secondary)
            }
        }
    }

    private func replayButton(title: String) -> some View {
        Button {
            guard !starting else { return }
            starting = true
            Task { @MainActor in
                let l = await GuideActions.catchup(ch, p, app: app)
                starting = false
                if let l { catchup = l }
            }
        } label: {
            HStack {
                if starting { ProgressView() }
                Label(title, systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
    }

    /// "Inizia tra 25 min" / "Inizia tra 2 h 10 min".
    private func startsIn(now: Date) -> String {
        let mins = max(1, Int(p.start.timeIntervalSince(now) / 60))
        if mins < 60 { return "Inizia tra \(mins) min" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "Inizia tra \(h) h" : "Inizia tra \(h) h \(m) min"
    }
}

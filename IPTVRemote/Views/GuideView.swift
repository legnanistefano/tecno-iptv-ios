import SwiftUI
import XtreamKit

/// Guida TV "a colpo d'occhio": per ogni canale il programma all'ora scelta
/// (Adesso, tra 1 ora, prima serata, domani...). Pensata per lo schermo del
/// telefono, dove una griglia orizzontale sarebbe illeggibile.
struct GuideView: View {
    @EnvironmentObject var app: AppState
    let channels: [XtreamLiveStream]
    let onPlay: (XtreamLiveStream) -> Void

    @State private var slot: Slot = .now
    @State private var detail: XtreamLiveStream?
    @State private var reminderDenied = false
    @ObservedObject private var reminders = ReminderManager.shared

    enum Slot: Hashable, CaseIterable {
        case now, plus1, plus2, evening, late, tomorrowEvening
        var label: String {
            switch self {
            case .now: return "Adesso"
            case .plus1: return "Tra 1 ora"
            case .plus2: return "Tra 2 ore"
            case .evening: return "Prima serata"
            case .late: return "Seconda serata"
            case .tomorrowEvening: return "Domani sera"
            }
        }
        func date(from now: Date) -> Date {
            let cal = Calendar.current
            func at(_ h: Int, _ m: Int, dayOffset: Int = 0) -> Date {
                let base = cal.date(byAdding: .day, value: dayOffset, to: now) ?? now
                return cal.date(bySettingHour: h, minute: m, second: 0, of: base) ?? now
            }
            switch self {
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
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let when = slot.date(from: ctx.date)
            VStack(spacing: 0) {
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
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                }
                if app.epgLoading && app.epg.isEmpty {
                    StatusView(message: "Scarico la guida TV…")
                } else if withGuide.isEmpty {
                    StatusView(message: "Guida TV non disponibile per questi canali.")
                } else {
                    List(withGuide) { ch in
                        guideRow(ch, at: when, now: ctx.date)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if slot == .now { onPlay(ch) } else { detail = ch }
                            }
                            .contextMenu { rowMenu(ch, at: when, now: ctx.date) }
                    }
                    .listStyle(.plain)
                }
            }
        }
        .navigationTitle("Guida TV")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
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
        // Tocco su un promemoria: chiudi la scheda canale, Live TV deve poter aprire il player.
        .onReceive(app.$pendingLiveStreamID) { id in if id != nil { detail = nil } }
        // Link tecno://tab/… o ricerca (widget, Siri): chiudi la scheda canale.
        .onReceive(app.$pendingTab) { t in if t != nil { detail = nil } }
        .onReceive(app.$pendingSearch) { q in if q != nil { detail = nil } }
        .task { app.ensureEPG() }
        .onAppear { reminders.pruneExpired() }
        .reminderDeniedAlert($reminderDenied)
    }

    // Menu contestuale: guarda, guida del canale, promemoria (programma mostrato e successivo).
    @ViewBuilder
    private func rowMenu(_ ch: XtreamLiveStream, at when: Date, now: Date) -> some View {
        let p = app.epg.current(for: ch.epgChannelId, at: when)
        let next = app.epg.next(for: ch.epgChannelId, at: when)
        if slot == .now {
            Button { onPlay(ch) } label: { Label("Guarda", systemImage: "play.fill") }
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
        let scope = app.listScope
        let streamId = ch.streamId, name = ch.name
        let title = p.title, start = p.start
        Task { @MainActor in
            let ok = await ReminderManager.shared.toggle(scope: scope, streamId: streamId, channelName: name,
                                                         title: title, start: start)
            if !ok { reminderDenied = true }
        }
    }

    private func guideRow(_ ch: XtreamLiveStream, at when: Date, now: Date) -> some View {
        let p = app.epg.current(for: ch.epgChannelId, at: when)
        return HStack(spacing: 12) {
            Poster(url: ch.icon, width: 46, height: 46, corner: 8, contentMode: .fit)
            VStack(alignment: .leading, spacing: 3) {
                Text(ch.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let p {
                    Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(Fmt.clock(p.start)) – \(Fmt.clock(p.stop))")
                        .font(.caption2).foregroundStyle(.secondary)
                    if slot == .now {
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
            } else if slot == .now {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 2)
    }
}

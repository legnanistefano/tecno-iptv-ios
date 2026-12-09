import SwiftUI
import UIKit
import XtreamKit

/// Guida a griglia: canali in righe (logo e nome fissi a sinistra), orari in
/// orizzontale (1 ora = 240 pt), programmi come blocchi lunghi quanto durano e una
/// linea rossa sull'ora attuale.
///
/// Con migliaia di canali una griglia di viste SwiftUI annidate sarebbe lentissima:
/// lo scorrimento è affidato a un unico UIScrollView trasparente sopra la griglia
/// (fisica nativa, orizzontale e verticale sincronizzati), e si disegnano solo le
/// righe visibili e solo i programmi nella finestra di tempo visibile.
struct GuideGridView: View {
    @EnvironmentObject var app: AppState
    /// Canali con guida, già filtrati (controllo genitori e categorie nascoste).
    let channels: [XtreamLiveStream]
    let onPlay: (XtreamLiveStream) -> Void
    /// Tocco su un programma (diretta / promemoria / catch-up / dettagli).
    let onSelect: (GuidePick) -> Void
    /// Pressione prolungata su un programma: scheda dettagli.
    let onDetails: (GuidePick) -> Void
    /// Pressione prolungata sul canale: scheda canale (guida e catchup).
    let onChannel: (XtreamLiveStream) -> Void

    // Misure della griglia.
    private let rowH: CGFloat = 64
    private let colW: CGFloat = 112
    private let headerH: CGFloat = 30
    private let ptPerHour: CGFloat = 240
    private var pps: CGFloat { ptPerHour / 3600 }

    @State private var offset: CGPoint = .zero
    @State private var now = Date()
    /// Inizio e fine della linea del tempo (giorni interi coperti dalla guida).
    @State private var timeline: GuideGridTimeline?
    @StateObject private var scroller = GuideGridScroller()
    @ObservedObject private var reminders = ReminderManager.shared

    /// Chiave per ricalcolare la linea del tempo quando cambiano guida o canali.
    private var rebuildKey: String {
        "\(app.epg.builtAt.timeIntervalSince1970)|\(channels.count)|\(channels.first?.streamId ?? "")"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let tl = timeline {
                dayBar(tl)
                GeometryReader { geo in
                    grid(tl, size: geo.size)
                }
            } else {
                StatusView(message: "Guida TV non disponibile per questi canali.")
            }
        }
        .onAppear { rebuild() }
        .onChange(of: rebuildKey) { _ in rebuild() }
        // Ora attuale (linea rossa, in onda/passato) aggiornata ogni 30 secondi.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                now = Date()
            }
        }
    }

    // MARK: - linea del tempo

    private func rebuild() {
        guard let r = app.epg.coveredRange(for: channels.map { $0.epgChannelId }) else {
            timeline = nil
            return
        }
        let cal = Calendar.current
        var start = cal.startOfDay(for: r.lowerBound)
        var end = cal.startOfDay(for: r.upperBound)
        if end < r.upperBound { end = cal.date(byAdding: .day, value: 1, to: end) ?? r.upperBound }
        // Guide molto lunghe: al massimo 8 giorni attorno a oggi.
        let today = cal.startOfDay(for: Date())
        if let minStart = cal.date(byAdding: .day, value: -3, to: today), start < minStart { start = minStart }
        if let maxEnd = cal.date(byAdding: .day, value: 5, to: today), end > maxEnd { end = maxEnd }
        guard end > start else { timeline = nil; return }
        let new = GuideGridTimeline(start: start, end: end, dataStart: r.lowerBound, dataEnd: r.upperBound)
        let old = timeline
        timeline = new
        now = Date()
        if let old {
            // Guida aggiornata con un altro inizio: resta sullo stesso orario.
            if old.start != new.start {
                scroller.scroll(toX: x(for: date(forX: offset.x, in: old), in: new), animated: false)
            }
        } else {
            // Prima apertura: mezz'ora prima di adesso.
            scroller.scroll(toX: x(for: Date().addingTimeInterval(-30 * 60), in: new), animated: false)
        }
    }

    private func x(for date: Date, in tl: GuideGridTimeline) -> CGFloat {
        CGFloat(date.timeIntervalSince(tl.start)) * pps
    }

    private func date(forX x: CGFloat, in tl: GuideGridTimeline) -> Date {
        tl.start.addingTimeInterval(TimeInterval(x / pps))
    }

    // MARK: - barra dei giorni

    private func dayBar(_ tl: GuideGridTimeline) -> some View {
        let shown = date(forX: offset.x + 60, in: tl)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    scroller.scroll(toX: x(for: Date().addingTimeInterval(-30 * 60), in: tl), animated: true)
                } label: {
                    Label("Adesso", systemImage: "clock")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.red.opacity(0.85))
                        .foregroundStyle(Color.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                ForEach(tl.days, id: \.self) { day in
                    let on = Calendar.current.isDate(day, inSameDayAs: shown)
                    Text(GuideActions.dayLabel(day, now: now))
                        .font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(on ? Color.accentColor : Color.secondary.opacity(0.18))
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .clipShape(Capsule())
                        .onTapGesture { scrollToDay(day, in: tl) }
                        .accessibilityAddTraits(on ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    /// Oggi = ora attuale; altri giorni = prima serata (entro i dati disponibili).
    private func scrollToDay(_ day: Date, in tl: GuideGridTimeline) {
        let cal = Calendar.current
        var target: Date
        if cal.isDateInToday(day) {
            target = Date()
        } else {
            target = cal.date(bySettingHour: 20, minute: 30, second: 0, of: day) ?? day
            let dayEnd = cal.date(byAdding: .day, value: 1, to: day) ?? day
            // Giorno passato di cui la guida ha solo le ultime ore: parti dal primo programma.
            if target < tl.dataStart, tl.dataStart < dayEnd { target = tl.dataStart.addingTimeInterval(30 * 60) }
            if target > tl.dataEnd, tl.dataEnd > day { target = tl.dataEnd }
        }
        scroller.scroll(toX: x(for: target.addingTimeInterval(-30 * 60), in: tl), animated: true)
    }

    // MARK: - griglia

    private func grid(_ tl: GuideGridTimeline, size: CGSize) -> some View {
        let areaW = max(0, size.width - colW)
        let bodyH = max(0, size.height - headerH)
        let timelineW = x(for: tl.end, in: tl)
        let rows = visibleRows(height: bodyH, tl: tl, areaW: areaW)
        let nowX = colW + x(for: now, in: tl) - offset.x

        return ZStack(alignment: .topLeading) {
            // Intestazione con le ore.
            header(tl, areaW: areaW)
                .frame(width: areaW, height: headerH, alignment: .topLeading)
                .clipped()
                .offset(x: colW)

            // Angolo in alto a sinistra: giorno mostrato.
            Text(GuideActions.dayLabel(date(forX: offset.x + areaW / 2, in: tl), now: now))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: colW, height: headerH)
                .background(Color(.systemBackground))

            // Programmi.
            programsLayer(rows, tl: tl, areaW: areaW)
                .frame(width: areaW, height: bodyH, alignment: .topLeading)
                .clipped()
                .offset(x: colW, y: headerH)

            // Linea rossa dell'ora attuale.
            if nowX >= colW && nowX <= size.width {
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 2, height: bodyH + 6)
                    .offset(x: nowX - 1, y: headerH - 6)
                    .allowsHitTesting(false)
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .offset(x: nowX - 4, y: headerH - 8)
                    .allowsHitTesting(false)
            }

            // Colonna fissa dei canali.
            channelColumn(rows)
                .frame(width: colW, height: bodyH, alignment: .topLeading)
                .clipped()
                .offset(y: headerH)

            // Scorrimento: un solo UIScrollView per tutta la griglia.
            GuideGridScrollDriver(contentSize: CGSize(width: colW + timelineW,
                                                 height: CGFloat(channels.count) * rowH),
                             scroller: scroller,
                             onScroll: { offset = $0 },
                             onTap: { pt, long in handleTouch(pt, long: long, tl: tl) })
                .frame(width: size.width, height: bodyH)
                .offset(y: headerH)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }

    /// Righe visibili con i programmi nella finestra di tempo visibile.
    private func visibleRows(height: CGFloat, tl: GuideGridTimeline, areaW: CGFloat) -> [GuideGridRow] {
        guard !channels.isEmpty, height > 0 else { return [] }
        let first = max(0, Int(floor(offset.y / rowH)))
        let last = min(channels.count - 1, Int(floor((offset.y + height) / rowH)))
        guard first <= last else { return [] }
        let from = date(forX: offset.x, in: tl)
        let to = date(forX: offset.x + areaW, in: tl)
        return (first...last).map { i in
            let ch = channels[i]
            return GuideGridRow(index: i, channel: ch,
                           programs: app.epg.programsInWindow(for: ch.epgChannelId, from: from, to: to))
        }
    }

    private func header(_ tl: GuideGridTimeline, areaW: CGFloat) -> some View {
        let step: TimeInterval = 30 * 60
        let from = date(forX: offset.x, in: tl)
        let to = date(forX: offset.x + areaW, in: tl)
        let firstTick = floor(from.timeIntervalSince(tl.start) / step) * step
        var ticks: [Date] = []
        var t = tl.start.addingTimeInterval(firstTick)
        while t <= to && ticks.count < 200 {
            ticks.append(t)
            t = t.addingTimeInterval(step)
        }
        let cal = Calendar.current
        return ZStack(alignment: .topLeading) {
            Color(.secondarySystemBackground)
            ForEach(ticks, id: \.self) { tick in
                let midnight = cal.component(.hour, from: tick) == 0 && cal.component(.minute, from: tick) == 0
                let fullHour = cal.component(.minute, from: tick) == 0
                HStack(spacing: 4) {
                    Rectangle()
                        .fill(Color.secondary.opacity(fullHour ? 0.6 : 0.3))
                        .frame(width: 1, height: fullHour ? headerH : headerH / 2)
                    Text(midnight ? GuideActions.dayLabel(tick, now: now) : Fmt.clock(tick))
                        .font(fullHour ? Font.caption.weight(.semibold) : Font.caption2)
                        .foregroundStyle(midnight ? Color.accentColor : (fullHour ? Color.primary : Color.secondary))
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(height: headerH, alignment: fullHour ? Alignment.center : Alignment.bottom)
                .offset(x: x(for: tick, in: tl) - offset.x)
            }
        }
    }

    private func programsLayer(_ rows: [GuideGridRow], tl: GuideGridTimeline, areaW: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color(.systemBackground)
            ForEach(rows) { row in
                let y = CGFloat(row.index) * rowH - offset.y
                ZStack(alignment: .topLeading) {
                    if row.index % 2 == 1 {
                        Color.secondary.opacity(0.05)
                    }
                    if row.programs.isEmpty {
                        Text("Nessuna informazione")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                            .frame(height: rowH)
                    }
                    ForEach(row.programs) { p in
                        block(p, channel: row.channel, tl: tl, areaW: areaW)
                    }
                }
                .frame(width: areaW, height: rowH, alignment: .topLeading)
                .offset(y: y)
            }
        }
    }

    private func block(_ p: EPGProgram, channel ch: XtreamLiveStream, tl: GuideGridTimeline, areaW: CGFloat) -> some View {
        let x0 = x(for: p.start, in: tl) - offset.x
        let x1 = x(for: p.stop, in: tl) - offset.x
        // Il blocco si disegna solo nella parte visibile (+ margine): niente viste larghe migliaia di punti.
        let left = max(x0, -20)
        let right = min(x1, areaW + 20)
        let w = max(0, right - left - 2)
        let timing = GuideTiming(p, now: now)
        let archive = timing != .future && GuideActions.canCatchup(ch, p, app: app, now: now)
        let reminder = timing == .future
            && reminders.isScheduled(scope: app.listScope, streamId: ch.streamId, start: p.start)
        // Testo "appiccicato" al bordo sinistro visibile se il programma è iniziato prima.
        let textInset = max(0, -(left + 1))
        // Avanzamento del programma in onda: dal bordo del blocco fino alla linea rossa.
        let nowX = x(for: now, in: tl) - offset.x
        let progressW = timing == .onAir ? min(w, max(0, nowX - (left + 1))) : 0
        return GuideGridProgramBlock(program: p, width: w, height: rowH - 4, textInset: textInset,
                                timing: timing, archive: archive, reminder: reminder,
                                progressWidth: progressW)
            .offset(x: left + 1, y: 2)
    }

    private func channelColumn(_ rows: [GuideGridRow]) -> some View {
        ZStack(alignment: .topLeading) {
            Color(.systemBackground)
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Poster(url: row.channel.icon, width: 34, height: 34, corner: 6, contentMode: .fit)
                    Text(row.channel.name)
                        .font(.caption2)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 6)
                .frame(width: colW, height: rowH)
                .background(row.index % 2 == 1 ? Color.secondary.opacity(0.05) : Color.clear)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1)
                }
                .offset(y: CGFloat(row.index) * rowH - offset.y)
            }
        }
    }

    // MARK: - tocchi

    /// `pt` è nel riquadro visibile della griglia (sotto l'intestazione).
    private func handleTouch(_ pt: CGPoint, long: Bool, tl: GuideGridTimeline) {
        let row = Int(floor((pt.y + offset.y) / rowH))
        guard row >= 0, row < channels.count else { return }
        let ch = channels[row]
        if pt.x < colW {
            // Logo del canale: tocco = diretta, pressione prolungata = scheda canale.
            if long { onChannel(ch) } else { onPlay(ch) }
            return
        }
        let when = date(forX: pt.x - colW + offset.x, in: tl)
        guard let p = app.epg.current(for: ch.epgChannelId, at: when) else { return }
        let pick = GuidePick(channel: ch, program: p)
        if long {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onDetails(pick)
        } else {
            onSelect(pick)
        }
    }
}

// MARK: - modelli

/// Linea del tempo della griglia: giorni interi, più l'intervallo realmente coperto dalla guida.
struct GuideGridTimeline: Equatable {
    let start: Date
    let end: Date
    let dataStart: Date
    let dataEnd: Date

    /// Inizio di ogni giorno della linea del tempo.
    var days: [Date] {
        let cal = Calendar.current
        var out: [Date] = []
        var d = start
        while d < end && out.count < 14 {
            out.append(d)
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        return out
    }
}

private struct GuideGridRow: Identifiable {
    let index: Int
    let channel: XtreamLiveStream
    let programs: [EPGProgram]
    var id: Int { index }
}

/// Blocco di un programma nella griglia.
private struct GuideGridProgramBlock: View {
    let program: EPGProgram
    let width: CGFloat
    let height: CGFloat
    let textInset: CGFloat
    let timing: GuideTiming
    let archive: Bool
    let reminder: Bool
    let progressWidth: CGFloat

    private var fill: Color {
        switch timing {
        case .onAir: return Color.accentColor.opacity(0.30)
        case .future: return Color.secondary.opacity(0.16)
        case .past: return Color.secondary.opacity(0.08)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(fill)
            if timing == .onAir {
                // Avanzamento del programma in onda.
                VStack {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: progressWidth, height: 3)
                }
                .frame(width: width, height: height, alignment: .leading)
            }
            if width > 22 {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        if reminder {
                            Image(systemName: "bell.fill").foregroundStyle(Color.yellow)
                        }
                        if archive {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.accentColor)
                        }
                        Text(program.title)
                            .foregroundStyle(timing == .past ? Color.secondary : Color.primary)
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                    Text("\(Fmt.clock(program.start)) – \(Fmt.clock(program.stop))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.leading, 6 + min(textInset, max(0, width - 40)))
                .padding(.trailing, 4)
                .padding(.vertical, 6)
                .frame(width: width, height: height, alignment: .topLeading)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - scorrimento (UIKit)

/// Riferimento al UIScrollView della griglia, per "Adesso" e la scelta del giorno.
@MainActor
final class GuideGridScroller: ObservableObject {
    weak var scrollView: GuideGridDriverScrollView?
    /// Posizione richiesta prima che la griglia abbia una dimensione.
    var pendingX: CGFloat?

    func scroll(toX x: CGFloat, animated: Bool) {
        guard let sv = scrollView, sv.bounds.width > 0 else {
            pendingX = x
            return
        }
        pendingX = nil
        sv.setContentOffset(sv.clamped(CGPoint(x: x, y: sv.contentOffset.y)), animated: animated)
    }
}

final class GuideGridDriverScrollView: UIScrollView {
    weak var scroller: GuideGridScroller?

    func clamped(_ p: CGPoint) -> CGPoint {
        let maxX = max(0, contentSize.width - bounds.width)
        let maxY = max(0, contentSize.height - bounds.height)
        return CGPoint(x: min(max(0, p.x), maxX), y: min(max(0, p.y), maxY))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Posizione iniziale ("adesso") applicata appena la griglia ha una dimensione.
        // Fuori dal ciclo di layout: lo spostamento aggiorna lo stato SwiftUI.
        if bounds.width > 0, contentSize.width > 0, let s = scroller, let x = s.pendingX {
            s.pendingX = nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.setContentOffset(self.clamped(CGPoint(x: x, y: self.contentOffset.y)), animated: false)
            }
        }
    }
}

/// UIScrollView trasparente sopra la griglia: comunica lo spostamento a SwiftUI e
/// riconosce tocco e pressione prolungata (punto nel riquadro visibile).
private struct GuideGridScrollDriver: UIViewRepresentable {
    let contentSize: CGSize
    let scroller: GuideGridScroller
    let onScroll: (CGPoint) -> Void
    let onTap: (CGPoint, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> GuideGridDriverScrollView {
        let sv = GuideGridDriverScrollView()
        sv.backgroundColor = .clear
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = true
        sv.alwaysBounceVertical = true
        sv.isDirectionalLockEnabled = true
        sv.contentInsetAdjustmentBehavior = .never
        sv.decelerationRate = .normal
        sv.delegate = context.coordinator
        sv.scroller = scroller
        scroller.scrollView = sv

        let long = UILongPressGestureRecognizer(target: context.coordinator,
                                                action: #selector(Coordinator.longPressed(_:)))
        long.minimumPressDuration = 0.45
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.tapped(_:)))
        tap.require(toFail: long)
        long.delegate = context.coordinator
        tap.delegate = context.coordinator
        sv.addGestureRecognizer(long)
        sv.addGestureRecognizer(tap)

        context.coordinator.updating = true
        sv.contentSize = contentSize
        context.coordinator.updating = false
        return sv
    }

    func updateUIView(_ sv: GuideGridDriverScrollView, context: Context) {
        context.coordinator.parent = self
        sv.scroller = scroller
        scroller.scrollView = sv
        if sv.contentSize != contentSize {
            context.coordinator.updating = true
            sv.contentSize = contentSize
            let c = sv.clamped(sv.contentOffset)
            if c != sv.contentOffset { sv.contentOffset = c }
            context.coordinator.updating = false
        }
        if let x = scroller.pendingX, sv.bounds.width > 0 {
            scroller.pendingX = nil
            let target = sv.clamped(CGPoint(x: x, y: sv.contentOffset.y))
            DispatchQueue.main.async { sv.setContentOffset(target, animated: false) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: GuideGridScrollDriver
        /// Durante updateUIView lo stato SwiftUI non si cambia subito.
        var updating = false

        init(parent: GuideGridScrollDriver) { self.parent = parent }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let p = scrollView.contentOffset
            if updating {
                let cb = parent.onScroll
                DispatchQueue.main.async { cb(p) }
            } else {
                parent.onScroll(p)
            }
        }

        /// Il tocco che ferma uno scorrimento in corso serve solo a fermarlo: non apre nulla.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let sv = gestureRecognizer.view as? UIScrollView else { return true }
            return !(sv.isDecelerating || sv.isDragging)
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let sv = g.view as? UIScrollView else { return }
            let loc = g.location(in: sv)
            parent.onTap(CGPoint(x: loc.x - sv.contentOffset.x, y: loc.y - sv.contentOffset.y), false)
        }

        @objc func longPressed(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let sv = g.view as? UIScrollView else { return }
            let loc = g.location(in: sv)
            parent.onTap(CGPoint(x: loc.x - sv.contentOffset.x, y: loc.y - sv.contentOffset.y), true)
        }
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

// >>> onda5-system
// Live Activity / Dynamic Island del canale in diretta (dati: Shared/TecnoActivity.swift,
// avvio e aggiornamenti: IPTVRemote/Services/LiveActivityManager.swift).
//
//   schermata di blocco  -> iniziali, canale, programma, barra del programma, REC
//   Dynamic Island       -> compatta: icona TV (punto rosso se registra) + tempo che manca
//                           minima: icona; espansa: canale + programma + barra

@available(iOS 16.1, *)
struct TecnoLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TecnoActivityAttributes.self) { context in
            TecnoActivityLockScreenView(state: context.state)
                .activityBackgroundTint(TecnoPalette.backgroundTop.opacity(0.92))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TecnoActivityBadge(state: context.state, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TecnoActivityRemaining(state: context.state)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.channelName)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        Text(context.state.programTitle ?? context.state.statusLabel)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    TecnoActivityProgress(state: context.state)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                TecnoActivityCompactIcon(state: context.state)
            } compactTrailing: {
                TecnoActivityRemaining(state: context.state)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .frame(maxWidth: 52)
            } minimal: {
                TecnoActivityCompactIcon(state: context.state)
            }
            .keylineTint(TecnoPalette.accentLight)
        }
    }
}

// MARK: - viste

/// Schermata di blocco.
@available(iOS 16.1, *)
struct TecnoActivityLockScreenView: View {
    let state: TecnoActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TecnoActivityBadge(state: state, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(state.channelName)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if state.recording {
                        TecnoRecBadge()
                    }
                    Spacer(minLength: 0)
                    Text(state.statusLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.paused ? Color.orange : TecnoPalette.accentLight)
                        .lineLimit(1)
                }
                Text(state.programTitle ?? "Programma non disponibile")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
                TecnoActivityProgress(state: state)
            }
        }
        .padding(14)
    }
}

/// Iniziali del canale in un cerchio (i loghi remoti non si caricano qui).
@available(iOS 16.1, *)
struct TecnoActivityBadge: View {
    let state: TecnoActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(TecnoPalette.accent)
            Text(state.initials)
                .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(4)
        }
        .frame(width: size, height: size)
    }
}

/// Icona compatta: TV, con il punto rosso se registra.
@available(iOS 16.1, *)
struct TecnoActivityCompactIcon: View {
    let state: TecnoActivityAttributes.ContentState

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: state.paused ? "pause.fill" : "tv.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TecnoPalette.accentLight)
            if state.recording {
                Circle()
                    .fill(Color.red)
                    .frame(width: 6, height: 6)
                    .offset(x: 3, y: -2)
            }
        }
    }
}

/// Tempo che manca alla fine del programma (o lo stato se la guida non c'è).
@available(iOS 16.1, *)
struct TecnoActivityRemaining: View {
    let state: TecnoActivityAttributes.ContentState

    var body: some View {
        if state.paused {
            Image(systemName: "pause.fill")
                .foregroundStyle(.orange)
        } else if let range = state.programInterval {
            Text(timerInterval: range, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(TecnoPalette.accentLight)
        } else if state.recording {
            Text("REC")
                .foregroundStyle(.red)
        } else {
            Text("LIVE")
                .foregroundStyle(TecnoPalette.accentLight)
        }
    }
}

/// Barra del programma: avanza da sola; ferma durante la pausa.
@available(iOS 16.1, *)
struct TecnoActivityProgress: View {
    let state: TecnoActivityAttributes.ContentState

    var body: some View {
        if let range = state.programInterval {
            VStack(spacing: 2) {
                if state.paused {
                    ProgressView(value: state.pausedProgress ?? 0)
                        .tint(Color.orange)
                } else {
                    ProgressView(timerInterval: range, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(TecnoPalette.accentLight)
                }
                HStack {
                    Text(range.lowerBound, style: .time)
                    Spacer()
                    Text(range.upperBound, style: .time)
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.6))
            }
        } else {
            Text("Guida TV non disponibile per questo canale")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
        }
    }
}

/// Etichetta rossa "REC".
struct TecnoRecBadge: View {
    var body: some View {
        Text("REC")
            .font(.system(size: 10, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.red))
    }
}
// <<< onda5-system

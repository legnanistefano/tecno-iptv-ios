import SwiftUI
import XtreamKit

// MARK: - Tastierino numerico (dirette)

enum ChannelKeypad {
    /// Numero digitato → posizione nella lista: prima il numero del canale (campo `num`
    /// di Xtream), altrimenti la posizione 1-based nella lista corrente.
    /// La posizione vale solo se la lista non ha numeri: con canali numerati un numero
    /// che manca qui non deve portare a un canale qualsiasi.
    static func index(for number: Int, in channels: [XtreamLiveStream]) -> Int? {
        if let i = channels.firstIndex(where: { $0.number == number }) { return i }
        if channels.contains(where: { ($0.number ?? 0) > 0 }) { return nil }
        if number >= 1 && number <= channels.count { return number - 1 }
        return nil
    }

    /// Numero da mostrare nel toast: quello del canale, altrimenti la posizione 1-based.
    static func displayNumber(of channel: XtreamLiveStream, position: Int) -> Int {
        if let n = channel.number, n > 0 { return n }
        return position + 1
    }
}

/// Tastierino 3×4 sopra il video: le cifre si accumulano (numero grande in alto a destra,
/// come sulla TV); dopo 2 secondi senza cifre, o con OK, chiama `onCommit`.
struct ChannelKeypadOverlay: View {
    @Binding var isPresented: Bool
    let onCommit: (Int) -> Void

    @State private var digits = ""
    @State private var commitTask: Task<Void, Never>?

    private let maxDigits = 4

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }

            if !digits.isEmpty {
                Text(digits)
                    .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 6)
                    .padding(.top, 40)
                    .padding(.trailing, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(1...3, id: \.self) { col in
                            digitKey(row * 3 + col)
                        }
                    }
                }
                HStack(spacing: 12) {
                    key(systemImage: "delete.left", label: "Cancella") { deleteLast() }
                    digitKey(0)
                    key(text: "OK", label: "Vai al canale") { commitNow() }
                        .disabled(digits.isEmpty)
                }
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .environment(\.colorScheme, .dark)
        }
        .onDisappear { commitTask?.cancel(); commitTask = nil }
    }

    private func digitKey(_ n: Int) -> some View {
        key(text: "\(n)", label: "\(n)") { press(n) }
    }

    private func key(text: String? = nil, systemImage: String? = nil, label: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 22, weight: .semibold))
                } else {
                    Text(text ?? "").font(.system(size: 28, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 68, height: 56)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func press(_ n: Int) {
        guard digits.count < maxDigits else { return }
        if digits == "0" { digits = "" }
        digits += "\(n)"
        scheduleCommit()
    }

    private func deleteLast() {
        guard !digits.isEmpty else { close(); return }
        digits.removeLast()
        if digits.isEmpty { commitTask?.cancel(); commitTask = nil } else { scheduleCommit() }
    }

    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            commitNow()
        }
    }

    private func commitNow() {
        commitTask?.cancel(); commitTask = nil
        let n = Int(digits)
        digits = ""
        isPresented = false
        if let n { onCommit(n) }
    }

    private func close() {
        commitTask?.cancel(); commitTask = nil
        digits = ""
        isPresented = false
    }
}

// MARK: - Solo audio

/// Al posto del video in modalità "Solo audio": fondo scuro, icona, canale e programma.
struct AudioOnlyBackdrop: View {
    let title: String
    let subtitle: String?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.10), Color(white: 0.02)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.white.opacity(0.85))
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                Label("Solo audio · video spento per risparmiare batteria", systemImage: "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 4)
            }
            .padding(32)
        }
        .allowsHitTesting(false)
    }
}

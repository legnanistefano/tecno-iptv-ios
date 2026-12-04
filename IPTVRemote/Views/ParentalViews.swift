import SwiftUI

/// Tastierino PIN a 4 cifre (controllo genitori).
struct PINPadView: View {
    let title: String
    var subtitle: String = ""
    /// true = PIN accettato (il foglio si chiude), false = errato (vibra e si azzera),
    /// nil = gestito dal chiamante (es. passa al foglio "Ripeti il PIN").
    let onComplete: (String) -> Bool?

    @Environment(\.dismiss) private var dismiss
    @State private var digits = ""
    @State private var shake = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                VStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(Color.accentColor)
                    Text(title).font(.title3.weight(.semibold))
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                HStack(spacing: 18) {
                    ForEach(0..<4, id: \.self) { i in
                        Circle()
                            .strokeBorder(Color.secondary, lineWidth: 1.5)
                            .background(Circle().fill(i < digits.count ? Color.primary : Color.clear))
                            .frame(width: 16, height: 16)
                    }
                }
                .offset(x: shake ? 10 : 0)
                .animation(shake ? .default.repeatCount(3, autoreverses: true).speed(5) : .default, value: shake)

                VStack(spacing: 14) {
                    ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                        HStack(spacing: 22) { ForEach(row, id: \.self) { key("\($0)") } }
                    }
                    HStack(spacing: 22) {
                        Color.clear.frame(width: 72, height: 72)
                        key("0")
                        Button { if !digits.isEmpty { digits.removeLast() } } label: {
                            Image(systemName: "delete.left").font(.title2)
                                .frame(width: 72, height: 72)
                        }
                        .foregroundStyle(.primary)
                        .accessibilityLabel("Cancella")
                    }
                }
                Spacer()
            }
            .padding(.top, 30)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func key(_ d: String) -> some View {
        Button {
            guard digits.count < 4 else { return }
            digits += d
            if digits.count == 4 {
                switch onComplete(digits) {
                case true?:
                    dismiss()
                case false?:
                    shake = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shake = false; digits = "" }
                case nil:
                    digits = ""
                }
            }
        } label: {
            Text(d).font(.title)
                .frame(width: 72, height: 72)
                .background(Color.secondary.opacity(0.15), in: Circle())
        }
        .foregroundStyle(.primary)
    }
}

/// Sezione Impostazioni → Controllo genitori.
struct ParentalSettingsSection: View {
    @EnvironmentObject var app: AppState
    @State private var sheet: Sheet?

    enum Sheet: Identifiable {
        case setPIN, confirmPIN(String), disable, unlock
        var id: String {
            switch self {
            case .setPIN: return "set"
            case .confirmPIN: return "confirm"
            case .disable: return "disable"
            case .unlock: return "unlock"
            }
        }
    }

    var body: some View {
        Section {
            Toggle("Nascondi contenuti per adulti", isOn: Binding(
                get: { app.parentalEnabled },
                set: { on in sheet = on ? .setPIN : .disable }
            ))
            if app.parentalEnabled {
                if app.adultUnlocked {
                    Button { app.lockAdult() } label: { Label("Blocca di nuovo", systemImage: "lock") }
                } else {
                    Button { sheet = .unlock } label: { Label("Sblocca fino alla chiusura dell'app", systemImage: "lock.open") }
                }
            }
        } header: {
            Text("Controllo genitori")
        } footer: {
            Text("Nasconde le categorie per adulti (XXX, Adult, 18+…) in Live, Film, Serie e Cerca. Per vederle o disattivare il blocco serve il PIN.")
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .setPIN:
                PINPadView(title: "Scegli un PIN", subtitle: "4 cifre, servirà per sbloccare") { pin in
                    sheet = .confirmPIN(pin)     // sostituisce il foglio con "Ripeti il PIN"
                    return nil
                }
            case .confirmPIN(let first):
                PINPadView(title: "Ripeti il PIN") { pin in
                    guard pin == first else { return false }
                    app.enableParental(pin: pin)
                    return true
                }
            case .disable:
                PINPadView(title: "Inserisci il PIN", subtitle: "per disattivare il blocco") { pin in
                    app.disableParental(pin: pin)
                }
            case .unlock:
                PINPadView(title: "Inserisci il PIN") { pin in
                    app.unlockAdult(pin: pin)
                }
            }
        }
    }
}

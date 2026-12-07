import SwiftUI
import ActivityKit

// >>> onda5-system
/// Sezione "Dynamic Island e schermata di blocco" delle Impostazioni:
/// Live Activity del canale in diretta e stato dei widget con i programmi (App Group).
struct SystemFeaturesSection: View {
    @AppStorage(LiveActivityManager.enabledKey) private var liveActivityOn = true

    var body: some View {
        Section {
            Toggle(isOn: $liveActivityOn) {
                Label("Attività in tempo reale", systemImage: "dot.radiowaves.left.and.right")
            }
            .onChange(of: liveActivityOn) { on in
                if !on { LiveActivityManager.shared.end() }
            }
            if liveActivityOn && !systemAllowsActivities {
                Text("Le Attività in tempo reale di Tecno sono disattivate in Impostazioni di iOS › Tecno.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            HStack {
                Text("Widget con i programmi")
                Spacer()
                Text(AppGroup.containerURL != nil ? "Attivi" : "Non disponibili")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Dynamic Island e schermata di blocco")
        } footer: {
            Text("Mentre guardi un canale in diretta, la Dynamic Island e la schermata di blocco mostrano canale, programma in onda e tempo che manca. I widget \"Ora in onda\" mostrano i programmi dei preferiti; senza App Group (dipende dalla firma) restano le scorciatoie fisse.\n\nSu iOS 18 puoi aggiungere \"Ultimo canale\" e \"Guida TV\" al Centro di Controllo: apri il Centro di Controllo, tieni premuto uno spazio vuoto › Aggiungi un controllo › Tecno.")
        }
    }

    private var systemAllowsActivities: Bool {
        if #available(iOS 16.1, *) {
            return ActivityAuthorizationInfo().areActivitiesEnabled
        }
        return false
    }
}
// <<< onda5-system

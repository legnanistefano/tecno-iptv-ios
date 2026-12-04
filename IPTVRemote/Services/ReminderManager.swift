import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// Promemoria dei programmi TV: una notifica locale qualche minuto prima
/// dell'inizio ("Tra 5 min su Rai 1"). Toccandola si apre il canale (vedi
/// `AppDelegate` e `AppState.pendingLiveStreamID`).
@MainActor
final class ReminderManager: ObservableObject {

    static let shared = ReminderManager()

    struct Reminder: Codable, Hashable, Identifiable {
        let id: String
        /// Account su cui è stato fissato (`AppState.listScope`): gli id dei canali
        /// si ripetono tra fornitori diversi.
        let scope: String
        let streamId: String
        let channelName: String
        let title: String
        let start: Date
    }

    /// Minuti di anticipo selezionabili.
    static let leadOptions = [0, 5, 10, 15]

    /// Promemoria programmati (per identificativo), salvati su disco.
    @Published private(set) var reminders: [String: Reminder] = [:]

    /// Minuti di anticipo dell'avviso (predefinito 5). Cambiandolo si
    /// riprogrammano i promemoria già fissati.
    @Published var leadMinutes: Int = 5 {
        didSet {
            guard leadMinutes != oldValue else { return }
            defaults.set(leadMinutes, forKey: Self.leadKey)
            rescheduleAll()
        }
    }

    /// Canale di un promemoria appena toccato, in attesa che l'interfaccia lo apra.
    @Published var tappedStreamID: String?
    /// Account del promemoria toccato (impostato prima di `tappedStreamID`).
    var tappedScope: String?

    private let defaults = UserDefaults.standard
    private static let storeKey = "programReminders"
    private static let leadKey = "reminderLeadMinutes"

    private init() {
        if defaults.object(forKey: Self.leadKey) != nil {
            let v = defaults.integer(forKey: Self.leadKey)
            leadMinutes = Self.leadOptions.contains(v) ? v : 5
        }
        if let d = defaults.data(forKey: Self.storeKey),
           let list = try? JSONDecoder().decode([Reminder].self, from: d) {
            reminders = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        pruneExpired()
    }

    // MARK: - API

    /// Identificativo stabile per (account, canale, inizio programma).
    static func identifier(scope: String, streamId: String, start: Date) -> String {
        "promemoria.\(scope).\(streamId).\(Int(start.timeIntervalSince1970))"
    }

    func isScheduled(scope: String, streamId: String, start: Date) -> Bool {
        reminders[Self.identifier(scope: scope, streamId: streamId, start: start)] != nil
    }

    /// Fissa il promemoria. Restituisce `false` se le notifiche sono negate
    /// (la vista mostra la spiegazione con il pulsante per le Impostazioni).
    @discardableResult
    func add(scope: String, streamId: String, channelName: String, title: String, start: Date) async -> Bool {
        guard start > Date() else { return true }      // programma già iniziato: niente da fare
        guard await ensureAuthorization() else { return false }
        let r = Reminder(id: Self.identifier(scope: scope, streamId: streamId, start: start),
                         scope: scope, streamId: streamId, channelName: channelName,
                         title: title, start: start)
        reminders[r.id] = r
        persist()
        enqueue(r)
        return true
    }

    func cancel(scope: String, streamId: String, start: Date) {
        let id = Self.identifier(scope: scope, streamId: streamId, start: start)
        reminders[id] = nil
        persist()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Aggiunge o toglie il promemoria. `false` = notifiche negate.
    @discardableResult
    func toggle(scope: String, streamId: String, channelName: String, title: String, start: Date) async -> Bool {
        if isScheduled(scope: scope, streamId: streamId, start: start) {
            cancel(scope: scope, streamId: streamId, start: start)
            return true
        }
        return await add(scope: scope, streamId: streamId, channelName: channelName,
                         title: title, start: start)
    }

    /// Toglie i promemoria di programmi già iniziati.
    func pruneExpired() {
        let now = Date()
        let old = reminders.values.filter { $0.start <= now }
        guard !old.isEmpty else { return }
        for r in old { reminders[r.id] = nil }
        persist()
    }

    // MARK: - interni

    private func ensureAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            let ok = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            return ok
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    private func enqueue(_ r: Reminder) {
        let now = Date()
        var fire = r.start.addingTimeInterval(-Double(leadMinutes) * 60)
        if fire <= now.addingTimeInterval(1) { fire = now.addingTimeInterval(2) }
        guard r.start > now else { return }
        let mins = max(0, Int((r.start.timeIntervalSince(fire) / 60).rounded()))

        let content = UNMutableNotificationContent()
        content.title = mins > 0 ? "Tra \(mins) min su \(r.channelName)" : "Inizia ora su \(r.channelName)"
        content.body = "\(r.title) · \(Fmt.clock(r.start))"
        content.sound = .default
        content.userInfo = ["streamId": r.streamId, "scope": r.scope]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSince(now)),
                                                        repeats: false)
        let req = UNNotificationRequest(identifier: r.id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    /// Nuovo anticipo: stessi identificativi, la richiesta in attesa viene sostituita.
    private func rescheduleAll() {
        pruneExpired()
        for r in reminders.values { enqueue(r) }
    }

    private func persist() {
        let list = reminders.values.sorted { $0.start < $1.start }
        if let d = try? JSONEncoder().encode(list) { defaults.set(d, forKey: Self.storeKey) }
    }
}

// MARK: - viste di supporto

/// Menu "Avvisami N min prima" (campanella nella barra in alto della guida e della scheda canale).
struct ReminderLeadMenu: View {
    @ObservedObject private var reminders = ReminderManager.shared

    var body: some View {
        Menu {
            Picker("Promemoria", selection: $reminders.leadMinutes) {
                ForEach(ReminderManager.leadOptions, id: \.self) { m in
                    Text(m == 0 ? "All'inizio del programma" : "\(m) min prima").tag(m)
                }
            }
        } label: {
            Image(systemName: "bell.badge")
        }
        .accessibilityLabel("Anticipo dei promemoria")
    }
}

/// Spiegazione quando le notifiche sono negate, con il pulsante per aprire le Impostazioni.
struct ReminderDeniedAlert: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert("Notifiche disattivate", isPresented: $isPresented) {
            Button("Apri Impostazioni") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Per ricevere i promemoria dei programmi consenti le notifiche a Tecno in Impostazioni › Notifiche.")
        }
    }
}

extension View {
    func reminderDeniedAlert(_ isPresented: Binding<Bool>) -> some View {
        modifier(ReminderDeniedAlert(isPresented: isPresented))
    }
}

import SwiftUI
import UIKit
import Network
import Combine
import CFNetwork
import Darwin

/// Cosa fare quando si apre un canale o un film con la VPN spenta.
enum VPNCheckMode: Int, CaseIterable, Identifiable {
    case off = 0, warn = 1, block = 2

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off:   return "Spento"
        case .warn:  return "Avvisa"
        case .block: return "Blocca"
        }
    }
}

/// Come accendere la VPN dall'app. Un'app non può accendere direttamente la VPN
/// di un'altra (OpenVPN Connect): o si lancia un Comando Rapido "Imposta VPN",
/// o si apre OpenVPN Connect e si tocca l'interruttore.
enum VPNActivationMethod: Int, CaseIterable, Identifiable {
    case shortcut = 0, openVPNApp = 1

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .shortcut:   return "Comando Rapido"
        case .openVPNApp: return "Apri OpenVPN Connect"
        }
    }
}

/// Rileva se una VPN è attiva e permette di accenderla.
///
/// Euristica di rilevamento (iOS non offre un'API pubblica "la VPN è accesa?"):
/// un'interfaccia tunnel (utun/tun/tap/ppp) accesa con un indirizzo IPv4 non
/// link-local, come quella che crea OpenVPN Connect.
/// Lo stato si ricontrolla a ogni cambio di rete (NWPathMonitor), al ritorno
/// in primo piano dell'app e periodicamente mentre è visibile `VPNGateView`.
@MainActor
final class VPNMonitor: ObservableObject {
    static let shared = VPNMonitor()

    /// Link di OpenVPN Connect sull'App Store (se l'app non è installata).
    static let openVPNAppStoreURL = URL(string: "https://apps.apple.com/app/openvpn-connect/id590379981")!
    /// Nome predefinito del Comando Rapido.
    static let defaultShortcutName = "Attiva VPN"

    private static let modeKey = "vpnCheckMode"
    private static let methodKey = "vpnActivationMethod"
    private static let shortcutKey = "vpnShortcutName"

    @Published private(set) var isActive: Bool
    /// Messaggio se non è stato possibile aprire Comandi Rapidi / OpenVPN.
    @Published var activationError: String?

    @Published var mode: VPNCheckMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
    }
    @Published var activationMethod: VPNActivationMethod {
        didSet { UserDefaults.standard.set(activationMethod.rawValue, forKey: Self.methodKey) }
    }
    @Published var shortcutName: String {
        didSet { UserDefaults.standard.set(shortcutName, forKey: Self.shortcutKey) }
    }

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "it.iptvremote.vpnmonitor")

    private init() {
        let d = UserDefaults.standard
        mode = (d.object(forKey: Self.modeKey) as? Int).flatMap { VPNCheckMode(rawValue: $0) } ?? .warn
        activationMethod = (d.object(forKey: Self.methodKey) as? Int).flatMap { VPNActivationMethod(rawValue: $0) } ?? .shortcut
        shortcutName = d.string(forKey: Self.shortcutKey) ?? Self.defaultShortcutName
        isActive = Self.detect()

        // A ogni cambio di rete (anche VPN che si accende/spegne) ricontrolla.
        // L'interfaccia del tunnel può ricevere l'indirizzo un attimo dopo: secondo controllo a 1,5 s.
        pathMonitor.pathUpdateHandler = { _ in
            Task { @MainActor in
                VPNMonitor.shared.refresh()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                VPNMonitor.shared.refresh()
            }
        }
        pathMonitor.start(queue: pathQueue)
    }

    /// Rileva di nuovo adesso.
    func refresh() {
        let active = Self.detect()
        if active != isActive { isActive = active }
        if active && activationError != nil { activationError = nil }
    }

    /// Ricontrolla subito e ancora per qualche secondo (la VPN impiega un po' a collegarsi).
    func refreshSoon() {
        refresh()
        Task { @MainActor in
            for delay in [1_000_000_000, 2_500_000_000, 5_000_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                VPNMonitor.shared.refresh()
            }
        }
    }

    /// true se prima di riprodurre `url` va mostrato `VPNGateView`.
    /// I file locali (download, registrazioni) non richiedono la VPN.
    /// Usa un rilevamento fresco; lo stato pubblicato si aggiorna subito dopo
    /// (non durante l'aggiornamento della vista che chiama).
    func needsGate(for url: URL) -> Bool {
        guard mode != .off, !url.isFileURL else { return false }
        let active = Self.detect()
        if active != isActive {
            Task { @MainActor in VPNMonitor.shared.refresh() }
        }
        return !active
    }

    /// Accende la VPN nel modo scelto nelle Impostazioni:
    /// lancia il Comando Rapido (che torna a tecno://vpn) oppure apre OpenVPN Connect.
    func activate() {
        activationError = nil
        switch activationMethod {
        case .shortcut:
            guard let url = shortcutURL() else {
                activationError = "Nome del comando rapido non valido."
                return
            }
            UIApplication.shared.open(url, options: [:]) { ok in
                if !ok {
                    Task { @MainActor in
                        VPNMonitor.shared.activationError = "Impossibile aprire Comandi Rapidi. Controlla che l'app sia installata."
                    }
                }
            }
        case .openVPNApp:
            guard let url = URL(string: "openvpn://") else { return }
            UIApplication.shared.open(url, options: [:]) { ok in
                if !ok {
                    // OpenVPN Connect non installata: apre la sua pagina sull'App Store.
                    Task { @MainActor in
                        UIApplication.shared.open(VPNMonitor.openVPNAppStoreURL, options: [:], completionHandler: nil)
                    }
                }
            }
        }
    }

    /// Gestisce i link tecno://… (ritorno dal Comando Rapido: tecno://vpn).
    /// Restituisce true se il link riguardava la VPN.
    @discardableResult
    func handleOpenURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "tecno", url.host?.lowercased() == "vpn" else { return false }
        if let q = url.query, q.contains("esito=errore") {
            activationError = "Il comando rapido «\(effectiveShortcutName)» non è riuscito. Controlla che esista e che usi l'azione «Imposta VPN»."
        }
        refreshSoon()
        return true
    }

    // MARK: - Comando Rapido

    private var effectiveShortcutName: String {
        let n = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? Self.defaultShortcutName : n
    }

    /// shortcuts://x-callback-url/run-shortcut?name=…&x-success=tecno://vpn
    private func shortcutURL() -> URL? {
        // Codifica anche & = + ? / : # (altrimenti spezzerebbero i parametri).
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?/:#")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        let s = "shortcuts://x-callback-url/run-shortcut"
            + "?name=\(enc(effectiveShortcutName))"
            + "&x-success=\(enc("tecno://vpn"))"
            + "&x-cancel=\(enc("tecno://vpn?esito=annullato"))"
            + "&x-error=\(enc("tecno://vpn?esito=errore"))"
        return URL(string: s)
    }

    // MARK: - Rilevamento

    /// true se c'è un tunnel VPN con un indirizzo IPv4 vero.
    /// (Il controllo su `__SCOPED__` delle impostazioni proxy è stato tolto: su iOS
    /// recenti elenca le utun di sistema anche senza VPN e dava "attiva" per errore.)
    nonisolated static func detect() -> Bool {
        !tunnelAddresses().isEmpty
    }

    /// Testo per le Impostazioni: cosa vede il rilevamento (utile se sbaglia).
    nonisolated static func diagnostics() -> String {
        let t = tunnelAddresses()
        return t.isEmpty ? "Nessun tunnel VPN rilevato"
                         : "Tunnel: " + t.map { "\($0.name) \($0.ip)" }.joined(separator: ", ")
    }

    /// Interfacce tunnel (utun/tun/tap/ppp) accese e in funzione con un IPv4 non
    /// link-local. Le utun di sistema (iCloud, Handoff, Private Relay) hanno solo
    /// IPv6; il tunnel di OpenVPN riceve un IPv4 (es. 10.8.0.x). Le ipsec sono
    /// escluse perché le usano anche le chiamate Wi-Fi dell'operatore.
    nonisolated private static func tunnelAddresses() -> [(name: String, ip: String)] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        let prefixes = ["utun", "ppp", "tap", "tun"]
        let wanted = Int32(IFF_UP | IFF_RUNNING)
        var found: [(name: String, ip: String)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            let ifa = p.pointee
            cursor = ifa.ifa_next
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(bitPattern: ifa.ifa_flags)
            guard flags & wanted == wanted else { continue }
            let name = String(cString: ifa.ifa_name).lowercased()
            guard prefixes.contains(where: { name.hasPrefix($0) }) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("169.254.") || ip == "0.0.0.0" { continue }   // link-local / vuoto
            found.append((name, ip))
        }
        return found
    }
}

// MARK: - Schermata "VPN non attiva"

/// Copertura a tutto schermo (scura, adatta sopra il player, verticale e orizzontale)
/// mostrata prima di riprodurre se la VPN è spenta.
/// Si chiude da sola (chiama `onContinue`) appena la VPN risulta attiva.
struct VPNGateView: View {
    let blocking: Bool
    let onContinue: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var monitor = VPNMonitor.shared
    @State private var waiting = false
    @State private var done = false

    init(blocking: Bool, onContinue: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.blocking = blocking
        self.onContinue = onContinue
        self.onCancel = onCancel
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            ZStack {
                Color.black.opacity(0.94).ignoresSafeArea()
                if wide {
                    HStack(spacing: 36) {
                        info.frame(maxWidth: 380)
                        buttons.frame(width: 280)
                    }
                    .padding(.horizontal, 24)
                } else {
                    VStack(spacing: 32) {
                        info
                        buttons.frame(maxWidth: 360)
                    }
                    .padding(.horizontal, 28)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .onReceive(monitor.$isActive.removeDuplicates()) { active in
            // Il valore pubblicato può essere vecchio (arriva subito all'iscrizione):
            // continua solo se un rilevamento fresco conferma che la VPN è attiva.
            if active && VPNMonitor.detect() { finish() }
        }
        // Mentre la schermata è visibile ricontrolla ogni 2 secondi.
        .task {
            while !Task.isCancelled && !done {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                monitor.refresh()
                // refresh() ha appena aggiornato isActive con un rilevamento fresco:
                // copre il caso in cui era già true e quindi non ha pubblicato nulla.
                if monitor.isActive { finish() }
            }
        }
    }

    private var info: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 46, weight: .regular))
                .foregroundStyle(.red)
            Text("VPN non attiva")
                .font(.title2.weight(.semibold))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if waiting {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("In attesa della VPN…")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
            }
            if let err = monitor.activationError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var message: String {
        if blocking {
            return "Le impostazioni richiedono la VPN per guardare. Attivala: la riproduzione parte da sola appena è collegata."
        }
        return "Stai per guardare senza VPN. Attivala ora (la riproduzione parte da sola appena è collegata) oppure continua lo stesso."
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button {
                waiting = true
                monitor.activate()
            } label: {
                Label("Attiva VPN", systemImage: "lock.shield.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if !blocking {
                Button {
                    finish()
                } label: {
                    Text("Guarda senza VPN")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .controlSize(.large)
            }

            Button {
                guard !done else { return }
                done = true
                onCancel()
            } label: {
                Text("Annulla")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    /// Chiama `onContinue` una sola volta.
    private func finish() {
        guard !done else { return }
        done = true
        onContinue()
    }
}

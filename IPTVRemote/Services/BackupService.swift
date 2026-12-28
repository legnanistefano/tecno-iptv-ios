import Foundation
import SwiftUI
import UniformTypeIdentifiers
import XtreamKit

// MARK: - valori

/// Un valore di UserDefaults in JSON con il tipo esplicito (`{"type": "int", "value": 12}`),
/// così il ripristino rimette esattamente lo stesso tipo (intero, decimale, sì/no, dati...).
enum BackupValue: Codable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case data(Data)
    case date(Date)
    case array([BackupValue])
    case dict([String: BackupValue])

    private enum CodingKeys: String, CodingKey { case type, value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = try c.decode(String.self, forKey: .type)
        switch t {
        case "string": self = .string(try c.decode(String.self, forKey: .value))
        case "int":    self = .int(try c.decode(Int.self, forKey: .value))
        case "double": self = .double(try c.decode(Double.self, forKey: .value))
        case "bool":   self = .bool(try c.decode(Bool.self, forKey: .value))
        case "data":   self = .data(try c.decode(Data.self, forKey: .value))
        case "date":   self = .date(try c.decode(Date.self, forKey: .value))
        case "array":  self = .array(try c.decode([BackupValue].self, forKey: .value))
        case "dict":   self = .dict(try c.decode([String: BackupValue].self, forKey: .value))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c,
                                                   debugDescription: "Tipo sconosciuto: \(t)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string(let v): try c.encode("string", forKey: .type); try c.encode(v, forKey: .value)
        case .int(let v):    try c.encode("int", forKey: .type);    try c.encode(v, forKey: .value)
        case .double(let v): try c.encode("double", forKey: .type); try c.encode(v, forKey: .value)
        case .bool(let v):   try c.encode("bool", forKey: .type);   try c.encode(v, forKey: .value)
        case .data(let v):   try c.encode("data", forKey: .type);   try c.encode(v, forKey: .value)
        case .date(let v):   try c.encode("date", forKey: .type);   try c.encode(v, forKey: .value)
        case .array(let v):  try c.encode("array", forKey: .type);  try c.encode(v, forKey: .value)
        case .dict(let v):   try c.encode("dict", forKey: .type);   try c.encode(v, forKey: .value)
        }
    }

    /// Da un oggetto di UserDefaults (tipi plist). `nil` se il tipo non è salvabile in JSON.
    init?(plist any: Any) {
        if let s = any as? String { self = .string(s); return }
        if let d = any as? Data { self = .data(d); return }
        if let d = any as? Date { self = .date(d); return }
        if let n = any as? NSNumber {
            if CFGetTypeID(n as CFTypeRef) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else if CFNumberIsFloatType(n as CFNumber) {
                let d = n.doubleValue
                guard d.isFinite else { return nil }      // NaN/infinito: il JSON non li accetta
                self = .double(d)
            } else {
                self = .int(n.intValue)
            }
            return
        }
        if let a = any as? [Any] {
            var out: [BackupValue] = []
            for el in a {
                guard let v = BackupValue(plist: el) else { return nil }
                out.append(v)
            }
            self = .array(out)
            return
        }
        if let dict = any as? [String: Any] {
            var out: [String: BackupValue] = [:]
            for (k, el) in dict {
                guard let v = BackupValue(plist: el) else { return nil }
                out[k] = v
            }
            self = .dict(out)
            return
        }
        return nil
    }

    /// Oggetto da passare a `UserDefaults.set(_:forKey:)`.
    var plist: Any {
        switch self {
        case .string(let v): return v
        case .int(let v):    return v
        case .double(let v): return v
        case .bool(let v):   return v
        case .data(let v):   return v
        case .date(let v):   return v
        case .array(let v):  return v.map { $0.plist }
        case .dict(let v):   return v.mapValues { $0.plist }
        }
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d):
            guard d.isFinite, d == d.rounded(), abs(d) < 1e15 else { return nil }
            return Int(d)
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        default: return nil
        }
    }

    var dataValue: Data? {
        if case .data(let d) = self { return d }
        return nil
    }

    /// Lista di sole stringhe (preferiti, recenti, categorie).
    var stringArray: [String]? {
        guard case .array(let a) = self else { return nil }
        var out: [String] = []
        for v in a {
            guard case .string(let s) = v else { return nil }
            out.append(s)
        }
        return out
    }

    /// Dizionario di numeri (ripresa visione in secondi).
    var numberDict: [String: Double]? {
        guard case .dict(let d) = self else { return nil }
        var out: [String: Double] = [:]
        for (k, v) in d {
            switch v {
            case .double(let x): out[k] = x
            case .int(let i): out[k] = Double(i)
            default: return nil
            }
        }
        return out
    }
}

// MARK: - account

/// Account salvati nel Portachiavi (solo se l'utente sceglie di includerli).
struct BackupAccounts: Codable, Sendable {
    var active: XtreamAccount?
    var saved: [XtreamAccount]
    /// onda5-player: chiave API di OpenSubtitles (Portachiavi), solo con account e password.
    var openSubtitlesKey: String?

    init(active: XtreamAccount?, saved: [XtreamAccount], openSubtitlesKey: String? = nil) {
        self.active = active
        self.saved = saved
        self.openSubtitlesKey = openSubtitlesKey
    }

    private enum CodingKeys: String, CodingKey { case active, saved, openSubtitlesKey }

    /// Tollerante: un account illeggibile viene saltato, gli altri restano.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try? c.decode(XtreamAccount.self, forKey: .active)
        let list = (try? c.decode([BackupLossy<XtreamAccount>].self, forKey: .saved)) ?? []
        saved = list.compactMap { $0.value }
        openSubtitlesKey = try? c.decodeIfPresent(String.self, forKey: .openSubtitlesKey)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(active, forKey: .active)
        try c.encode(saved, forKey: .saved)
        try c.encodeIfPresent(openSubtitlesKey, forKey: .openSubtitlesKey)
    }
}

/// Decodifica "senza errori": se l'elemento non è valido resta `nil`.
private struct BackupLossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private struct BackupDynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

// MARK: - file

/// File di backup: `{format, version, createdAt, appVersion, sections}`.
/// `sections` contiene una voce per sezione (chiave di UserDefaults → valore)
/// più `accounts` se l'utente ha incluso account e password.
struct BackupFile: Codable, Sendable {
    static let formatID = "tecno-backup"
    static let currentVersion = 1

    var format: String
    var version: Int
    var createdAt: Date?
    var appVersion: String
    /// Sezione (`BackupSection.rawValue`) → chiave → valore.
    var prefs: [String: [String: BackupValue]]
    var accounts: BackupAccounts?

    init(createdAt: Date, appVersion: String, prefs: [String: [String: BackupValue]], accounts: BackupAccounts?) {
        self.format = Self.formatID
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.prefs = prefs
        self.accounts = accounts
    }

    private enum CodingKeys: String, CodingKey { case format, version, createdAt, appVersion, sections }
    private static let accountsSection = "accounts"

    init(from decoder: Decoder) throws {
        let c: KeyedDecodingContainer<CodingKeys>
        do { c = try decoder.container(keyedBy: CodingKeys.self) } catch { throw BackupError.notABackup }
        format = (try? c.decode(String.self, forKey: .format)) ?? ""
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        createdAt = try? c.decode(Date.self, forKey: .createdAt)
        appVersion = (try? c.decode(String.self, forKey: .appVersion)) ?? ""
        guard c.contains(.sections),
              let s = try? c.nestedContainer(keyedBy: BackupDynamicKey.self, forKey: .sections)
        else { throw BackupError.notABackup }
        var prefs: [String: [String: BackupValue]] = [:]
        var accounts: BackupAccounts?
        for k in s.allKeys {
            if k.stringValue == Self.accountsSection {
                accounts = try? s.decode(BackupAccounts.self, forKey: k)
                continue
            }
            // Voci illeggibili (tipo sconosciuto, valore rotto) saltate una per una.
            if let d = try? s.decode([String: BackupLossy<BackupValue>].self, forKey: k) {
                prefs[k.stringValue] = d.compactMapValues { $0.value }
            }
        }
        self.prefs = prefs
        self.accounts = accounts
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encode(appVersion, forKey: .appVersion)
        var s = c.nestedContainer(keyedBy: BackupDynamicKey.self, forKey: .sections)
        for name in prefs.keys.sorted() {
            try s.encode(prefs[name] ?? [:], forKey: BackupDynamicKey(name))
        }
        if let accounts {
            try s.encode(accounts, forKey: BackupDynamicKey(Self.accountsSection))
        }
    }
}

/// Documento per `.fileExporter` ("Salva in File").
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let d = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = d
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - errori

enum BackupError: LocalizedError {
    case empty, notJSON, notABackup, emptyBackup, tooLarge
    case unreadable(String)
    case write(String)

    var errorDescription: String? {
        switch self {
        case .empty:       return "Il file è vuoto."
        case .notJSON:     return "Il file non è un JSON valido: potrebbe essere danneggiato o non essere un backup di Tecno."
        case .notABackup:  return "Questo file non è un backup di Tecno."
        case .emptyBackup: return "Il backup non contiene impostazioni da ripristinare."
        case .tooLarge:    return "Il file è troppo grande per essere un backup di Tecno (massimo 20 MB)."
        case .unreadable(let s): return "Impossibile leggere il file: \(s)"
        case .write(let s):      return "Impossibile creare il file di backup: \(s)"
        }
    }
}

// MARK: - sezioni e chiavi

/// Gruppi di preferenze, per l'anteprima e per le regole di "Unisci".
enum BackupSection: String, CaseIterable, Identifiable {
    case settings, favorites, recents, categories, resume, reminders, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .settings:   return "Impostazioni"
        case .favorites:  return "Preferiti"
        case .recents:    return "Canali recenti"
        case .categories: return "Categorie nascoste e ordinate"
        case .resume:     return "Continua a guardare"
        case .reminders:  return "Promemoria"
        case .other:      return "Altre preferenze"
        }
    }

    var icon: String {
        switch self {
        case .settings:   return "gearshape"
        case .favorites:  return "star"
        case .recents:    return "clock.arrow.circlepath"
        case .categories: return "list.bullet.indent"
        case .resume:     return "play.circle"
        case .reminders:  return "bell"
        case .other:      return "ellipsis.circle"
        }
    }
}

/// Le chiavi di UserDefaults dell'app (cercate in tutto il codice) e come vanno trattate.
enum BackupKeys {
    static let favorites = "favorites"
    static let resume = "resume"
    static let resumeMeta = "resumeMeta"
    static let reminders = "programReminders"
    static let reminderLead = "reminderLeadMinutes"
    static let lastLiveChannel = "lastLiveChannel"
    static let recentPrefix = "recentChannels."
    static let hiddenPrefix = "hiddenCats."
    static let orderPrefix = "catOrder."
    /// Piattaforme, per account: voti, ordine della lista, serie delle puntate, titoli tolti da "Continua".
    static let platformPrefix = "pf."

    /// "Visti di recente" tenuti per account (vedi `AppState.maxRecentChannels`).
    static let maxRecentChannels = 20

    /// Impostazioni note.
    static let settingsKeys: Set<String> = [
        "autoRefreshHours", "liveFormat",                         // AppState
        "videoFit", "subtitleScale",                              // player VLC
        "home.start", "home.platforms",                           // Home
        "parentalEnabled", "parentalPIN",                         // controllo genitori
        "vpnCheckMode", "vpnActivationMethod", "vpnShortcutName", // VPNMonitor
        reminderLead,                                             // ReminderManager
        "sortLive", "sortVOD", "sortSeries",                      // @AppStorage delle liste
        "downloadsWiFiOnly",
        // >>> onda5-player
        "audioNormalize", "subtitleLanguage", "subtitleAutoSearch",
        // <<< onda5-player
        "liveActivityEnabled",                                    // onda5-system (LiveActivityManager)
        "playerPreviewOnHold"                                     // onda5-social (anteprima)
    ]

    /// Prefissi delle impostazioni, così anche le chiavi aggiunte in futuro finiscono nel backup.
    static let settingsPrefixes = ["vpn", "parental", "sort", "subtitle", "video", "guide", "guida",
                                   "epg", "download", "reminder", "player", "audio", "autoRefresh",
                                   "cast", "multi", "widget", "siri"]

    /// Chiavi di sistema/librerie che possono finire nel dominio dell'app: mai nel backup.
    private static let excludedPrefixes = ["com.", "apple", "webkit", "vlc", "kvlc", "nsui", "ak", "intents"]

    /// Vero per le chiavi scritte dall'app (camelCase minuscolo), falso per quelle
    /// di iOS e delle librerie (AppleLanguages, NS..., com.apple..., WebKit...).
    static func isAppKey(_ key: String) -> Bool {
        guard let f = key.first, f.isASCII, f.isLowercase else { return false }
        let low = key.lowercased()
        return !excludedPrefixes.contains { low.hasPrefix($0) }
    }

    static func section(for key: String) -> BackupSection {
        if key == favorites { return .favorites }
        if key == lastLiveChannel || key.hasPrefix(recentPrefix) { return .recents }
        if key.hasPrefix(hiddenPrefix) || key.hasPrefix(orderPrefix) { return .categories }
        if key == resume || key == resumeMeta || key.hasPrefix(platformPrefix) { return .resume }
        if key == reminders { return .reminders }
        if settingsKeys.contains(key) || settingsPrefixes.contains(where: { key.hasPrefix($0) }) { return .settings }
        return .other
    }

    fileprivate enum Expect { case strings, int, bool, string, numberDict, resumeMeta, reminders, any }

    fileprivate static func expectation(for key: String) -> Expect {
        if key == favorites || key.hasPrefix(recentPrefix) || key.hasPrefix(hiddenPrefix) || key.hasPrefix(orderPrefix) {
            return .strings
        }
        switch key {
        case resume: return .numberDict
        case resumeMeta: return .resumeMeta
        case reminders: return .reminders
        case "autoRefreshHours", "videoFit", "subtitleScale", "vpnCheckMode", "vpnActivationMethod",
             reminderLead, "sortLive", "sortVOD", "sortSeries":
            return .int
        case "parentalEnabled", "downloadsWiFiOnly": return .bool
        case "liveFormat", "vpnShortcutName", "parentalPIN", lastLiveChannel: return .string
        // >>> onda5-player
        case "audioNormalize", "subtitleAutoSearch": return .bool
        case "liveActivityEnabled", "playerPreviewOnHold": return .bool   // onda5 (merge)
        case "subtitleLanguage": return .string
        // <<< onda5-player
        default: return .any
        }
    }

    /// Controlla (e normalizza) il valore letto dal file. `nil` = valore non valido per quella chiave.
    static func validated(_ v: BackupValue, for key: String) -> BackupValue? {
        switch expectation(for: key) {
        case .strings:
            return v.stringArray.map { .array($0.map { .string($0) }) }
        case .int:
            return v.intValue.map { .int($0) }
        case .bool:
            return v.boolValue.map { .bool($0) }
        case .string:
            return v.stringValue.map { .string($0) }
        case .numberDict:
            guard let d = v.numberDict, d.values.allSatisfy({ $0.isFinite }) else { return nil }
            return .dict(d.mapValues { .double($0) })
        case .resumeMeta:
            guard let data = v.dataValue,
                  (try? JSONDecoder().decode([String: ResumeMeta].self, from: data)) != nil else { return nil }
            return v
        case .reminders:
            guard let data = v.dataValue,
                  (try? JSONDecoder().decode([ReminderManager.Reminder].self, from: data)) != nil else { return nil }
            return v
        case .any:
            return v
        }
    }
}

// MARK: - anteprima, opzioni, esito

/// Cosa contiene un backup (mostrato prima di ripristinarlo).
struct BackupSummary {
    struct Item: Identifiable {
        let section: BackupSection
        let detail: String
        var id: String { section.rawValue }
    }

    var createdAt: Date?
    var appVersion: String
    var version: Int
    /// Creato da una versione più recente dell'app: alcune voci potrebbero essere ignorate.
    var newerFormat: Bool
    var items: [Item]
    /// Voci non valide che il ripristino salterà.
    var invalidEntries: Int
    var accounts: Int
    var activeAccount: XtreamAccount?
}

enum BackupRestoreMode: String, CaseIterable, Identifiable {
    case merge, replace
    var id: String { rawValue }
    var title: String { self == .merge ? "Unisci" : "Sostituisci" }
    var explanation: String {
        switch self {
        case .merge:
            return "Unisci: preferiti, canali recenti, categorie, «Continua a guardare» e promemoria del backup si aggiungono a quelli già presenti. Le impostazioni vengono sovrascritte con quelle del backup."
        case .replace:
            return "Sostituisci: preferiti, canali recenti, categorie, «Continua a guardare», promemoria e impostazioni attuali vengono cancellati e sostituiti da quelli del backup."
        }
    }
}

struct BackupRestoreOptions {
    var mode: BackupRestoreMode
    var restoreAccounts: Bool
    var switchToBackupAccount: Bool
}

/// Esito del ripristino, riassunto nell'avviso finale.
struct BackupRestoreReport {
    var applied = 0
    var skipped = 0
    var remindersScheduled = 0
    var remindersExpired = 0
    var remindersNotScheduled = 0
    var accountsRestored = 0
    var switchedTo: String?
    var switchError: String?
    /// Account del backup su cui passare dopo l'OK dell'avviso (il cambio chiude le Impostazioni).
    var pendingSwitch: XtreamAccount?
    var restartAdvised = false

    var message: String {
        var lines: [String] = []
        lines.append(applied == 1 ? "1 preferenza ripristinata." : "\(applied) preferenze ripristinate.")
        if remindersScheduled > 0 { lines.append("Promemoria programmati: \(remindersScheduled).") }
        if remindersExpired > 0 { lines.append("Promemoria scaduti non ripristinati: \(remindersExpired).") }
        if remindersNotScheduled > 0 {
            lines.append("\(remindersNotScheduled) promemoria non programmati: consenti le notifiche a Tecno in Impostazioni › Notifiche.")
        }
        if accountsRestored > 0 { lines.append("Account ripristinati: \(accountsRestored).") }
        if let switchedTo { lines.append("Ora sei sull'account «\(switchedTo)».") }
        if let switchError { lines.append("Cambio account non riuscito: \(switchError)") }
        if let a = pendingSwitch { lines.append("Tocca OK per passare all'account «\(a.username)».") }
        if skipped > 0 { lines.append("Voci non valide ignorate: \(skipped).") }
        if restartAdvised {
            lines.append("Alcune preferenze vengono lette solo all'avvio: chiudi Tecno dal selettore delle app e riaprila.")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - servizio

/// Dimensione massima di un file di backup accettato in lettura.
private let backupMaxFileSize = 20 * 1024 * 1024

/// Esporta le preferenze dell'app (UserDefaults e, a scelta, account del Portachiavi)
/// in un file JSON e le ripristina. Download e registrazioni non sono inclusi.
@MainActor
enum BackupService {

    private static let accountsKey = "xtream.accounts"

    // MARK: esporta

    /// "Tecno-backup-2026-12-06.json"
    static func fileName(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return "Tecno-backup-\(f.string(from: date)).json"
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = info["CFBundleVersion"] as? String ?? ""
        return b.isEmpty ? v : "\(v) (\(b))"
    }

    /// Le preferenze dell'app ora (solo il dominio dell'app, senza le chiavi di sistema).
    private static func appDefaults() -> [String: Any] {
        let d = UserDefaults.standard
        let all: [String: Any]
        if let id = Bundle.main.bundleIdentifier, let dom = d.persistentDomain(forName: id) {
            all = dom
        } else {
            all = d.dictionaryRepresentation()
        }
        return all.filter { BackupKeys.isAppKey($0.key) }
    }

    /// Fotografia delle preferenze attuali.
    static func makeBackup(app: AppState, includeAccounts: Bool) -> BackupFile {
        app.commitResume()      // la posizione di visione in memoria va prima su disco
        var prefs: [String: [String: BackupValue]] = [:]
        for (k, any) in appDefaults() {
            guard let v = BackupValue(plist: any) else { continue }
            prefs[BackupKeys.section(for: k).rawValue, default: [:]][k] = v
        }
        var accounts: BackupAccounts?
        if includeAccounts {
            let saved = Keychain.load(key: accountsKey)
                .flatMap { try? JSONDecoder().decode([XtreamAccount].self, from: $0) } ?? []
            let active = Keychain.load()
                .flatMap { try? JSONDecoder().decode(XtreamAccount.self, from: $0) }
            // onda5-player: la chiave OpenSubtitles viaggia solo insieme alle password.
            let osKey = OpenSubtitlesSettings.apiKey
            accounts = BackupAccounts(active: active, saved: saved, openSubtitlesKey: osKey.isEmpty ? nil : osKey)
        }
        return BackupFile(createdAt: Date(), appVersion: appVersion, prefs: prefs, accounts: accounts)
    }

    static func encode(_ file: BackupFile) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        do { return try enc.encode(file) } catch { throw BackupError.write(error.localizedDescription) }
    }

    /// Scrive il file nella cartella temporanea (per Condividi). Toglie i backup precedenti.
    static func writeTemporaryFile(_ data: Data, name: String) throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Backup", isDirectory: true)
        try? fm.removeItem(at: dir)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            throw BackupError.write(error.localizedDescription)
        }
    }

    /// Toglie i file temporanei (possono contenere password).
    static func removeTemporaryFiles() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Backup", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: leggi

    /// Legge un file scelto con `.fileImporter` (anche da iCloud Drive: lo scarica se serve).
    nonisolated static func read(url: URL) throws -> BackupFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var coordError: NSError?
        var result: Result<Data, Error> = .failure(BackupError.unreadable("file non disponibile"))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordError) { u in
            if let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > backupMaxFileSize {
                result = .failure(BackupError.tooLarge)
                return
            }
            do { result = .success(try Data(contentsOf: u)) } catch { result = .failure(error) }
        }
        if let coordError { throw BackupError.unreadable(coordError.localizedDescription) }
        switch result {
        case .success(let data):
            return try decode(data)
        case .failure(let e as BackupError):
            throw e
        case .failure(let e):
            throw BackupError.unreadable(e.localizedDescription)
        }
    }

    nonisolated static func decode(_ data: Data) throws -> BackupFile {
        guard !data.isEmpty else { throw BackupError.empty }
        guard data.count <= backupMaxFileSize else { throw BackupError.tooLarge }
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { throw BackupError.notJSON }
        guard obj is [String: Any] else { throw BackupError.notABackup }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let file: BackupFile
        do {
            file = try dec.decode(BackupFile.self, from: data)
        } catch let e as BackupError {
            throw e
        } catch {
            throw BackupError.notABackup
        }
        if !file.format.isEmpty, file.format != BackupFile.formatID { throw BackupError.notABackup }
        if file.prefs.values.allSatisfy({ $0.isEmpty }), (file.accounts?.saved.isEmpty ?? true), file.accounts?.active == nil {
            throw BackupError.emptyBackup
        }
        return file
    }

    /// Tutte le voci valide del file (una chiave = un valore), più il numero di quelle scartate.
    /// La sezione si ricalcola dalla chiave: i file di versioni future restano leggibili.
    private static func entries(of file: BackupFile) -> (values: [String: BackupValue], invalid: Int) {
        var out: [String: BackupValue] = [:]
        var invalid = 0
        for name in file.prefs.keys.sorted() {
            for (k, v) in file.prefs[name] ?? [:] {
                guard BackupKeys.isAppKey(k) else { invalid += 1; continue }
                if let ok = BackupKeys.validated(v, for: k) { out[k] = ok } else { invalid += 1 }
            }
        }
        return (out, invalid)
    }

    static func summary(of file: BackupFile) -> BackupSummary {
        let (values, invalid) = entries(of: file)
        var bySection: [BackupSection: [String: BackupValue]] = [:]
        for (k, v) in values { bySection[BackupKeys.section(for: k), default: [:]][k] = v }

        var items: [BackupSummary.Item] = []
        for s in BackupSection.allCases {
            guard let dict = bySection[s], !dict.isEmpty else { continue }
            let detail: String
            switch s {
            case .favorites:
                let n = dict[BackupKeys.favorites]?.stringArray?.count ?? 0
                detail = n == 1 ? "1 elemento" : "\(n) elementi"
            case .recents:
                let n = dict.filter { $0.key.hasPrefix(BackupKeys.recentPrefix) }
                    .reduce(0) { $0 + ($1.value.stringArray?.count ?? 0) }
                detail = n == 1 ? "1 canale" : "\(n) canali"
            case .categories:
                let hidden = dict.filter { $0.key.hasPrefix(BackupKeys.hiddenPrefix) }
                    .reduce(0) { $0 + ($1.value.stringArray?.count ?? 0) }
                let orders = dict.keys.filter { $0.hasPrefix(BackupKeys.orderPrefix) }.count
                detail = "\(hidden) nascoste · \(orders) \(orders == 1 ? "ordine" : "ordini")"
            case .resume:
                let n: Int
                if let data = dict[BackupKeys.resumeMeta]?.dataValue,
                   let m = try? JSONDecoder().decode([String: ResumeMeta].self, from: data) {
                    n = m.values.filter { $0.inProgress }.count
                } else {
                    n = dict[BackupKeys.resume]?.numberDict?.count ?? 0
                }
                detail = n == 1 ? "1 titolo" : "\(n) titoli"
            case .reminders:
                let list = reminders(in: dict)
                let future = list.filter { $0.start > Date() }.count
                let expired = list.count - future
                detail = expired > 0 ? "\(future) da programmare · \(expired) scaduti" : "\(future) da programmare"
            case .settings:
                detail = dict.count == 1 ? "1 impostazione" : "\(dict.count) impostazioni"
            case .other:
                detail = dict.count == 1 ? "1 voce" : "\(dict.count) voci"
            }
            items.append(.init(section: s, detail: detail))
        }

        var accountCount = file.accounts?.saved.count ?? 0
        if let a = file.accounts?.active, !(file.accounts?.saved.contains(where: { same($0, a) }) ?? false) {
            accountCount += 1
        }
        return BackupSummary(createdAt: file.createdAt,
                             appVersion: file.appVersion,
                             version: file.version,
                             newerFormat: file.version > BackupFile.currentVersion,
                             items: items,
                             invalidEntries: invalid,
                             accounts: accountCount,
                             activeAccount: file.accounts?.active)
    }

    private static func reminders(in dict: [String: BackupValue]) -> [ReminderManager.Reminder] {
        guard let data = dict[BackupKeys.reminders]?.dataValue else { return [] }
        return (try? JSONDecoder().decode([ReminderManager.Reminder].self, from: data)) ?? []
    }

    /// Stesso account (server + utente), password a parte.
    static func same(_ a: XtreamAccount, _ b: XtreamAccount) -> Bool {
        a.server == b.server && a.username == b.username
    }

    // MARK: ripristina

    static func restore(_ file: BackupFile, options: BackupRestoreOptions, app: AppState) async -> BackupRestoreReport {
        var report = BackupRestoreReport()
        let d = UserDefaults.standard
        let merge = options.mode == .merge
        let (values, invalid) = entries(of: file)
        report.skipped = invalid

        app.commitResume()      // la posizione in memoria va su disco prima di unire/sostituire
        let local = appDefaults()

        // Ripresa: per ogni voce vince la visione più recente (stessa regola di resumeMeta).
        let metaDec = JSONDecoder()
        let localMeta: [String: ResumeMeta] = (local[BackupKeys.resumeMeta] as? Data)
            .flatMap { try? metaDec.decode([String: ResumeMeta].self, from: $0) } ?? [:]
        let backupMeta: [String: ResumeMeta] = values[BackupKeys.resumeMeta]?.dataValue
            .flatMap { try? metaDec.decode([String: ResumeMeta].self, from: $0) } ?? [:]

        // Sostituisci: via le voci attuali delle sezioni gestite. Le "altre preferenze"
        // (di funzioni che questa versione non conosce) si sovrascrivono soltanto.
        if !merge {
            for k in local.keys {
                switch BackupKeys.section(for: k) {
                case .settings, .favorites, .recents, .categories, .resume:
                    d.removeObject(forKey: k)
                case .reminders, .other:
                    break
                }
            }
        }

        var needsRestart = false
        for k in values.keys.sorted() {
            guard let v = values[k] else { continue }
            let section = BackupKeys.section(for: k)
            if section == .reminders { continue }          // via ReminderManager, più sotto
            // Preferenze che questa versione non sa ricaricare al volo: meglio riavviare.
            if section == .other || (section == .settings && !BackupKeys.settingsKeys.contains(k)) {
                needsRestart = true
            }
            var value = v
            if merge, let oldAny = local[k], let old = BackupValue(plist: oldAny),
               let merged = mergedValue(key: k, backup: v, local: old,
                                       localMeta: localMeta, backupMeta: backupMeta) {
                value = merged
            }
            d.set(value.plist, forKey: k)
            report.applied += 1
        }

        syncServices()

        if options.restoreAccounts, let acc = file.accounts {
            report.accountsRestored = restoreAccounts(acc, merge: merge, app: app)
            // >>> onda5-player: chiave OpenSubtitles (con "Unisci" resta quella già presente)
            if let k = acc.openSubtitlesKey, !k.isEmpty, !(merge && OpenSubtitlesSettings.hasKey) {
                OpenSubtitlesSettings.apiKey = k
            }
            // <<< onda5-player
        }

        // Tutto ciò che AppState tiene in memoria (preferiti, ripresa, PIN, account, recenti, categorie).
        app.reloadAfterRestore()

        // Promemoria: si riprogrammano con le notifiche locali.
        let rm = ReminderManager.shared
        if !merge {
            for r in Array(rm.reminders.values) {
                rm.cancel(scope: r.scope, streamId: r.streamId, start: r.start)
            }
        }
        let list = reminders(in: values)
        let now = Date()
        let future = list.filter { $0.start > now }.sorted { $0.start < $1.start }
        report.remindersExpired = list.count - future.count
        var denied = false
        for r in future {
            if denied { report.remindersNotScheduled += 1; continue }
            if rm.isScheduled(scope: r.scope, streamId: r.streamId, start: r.start) {
                report.remindersScheduled += 1
                continue
            }
            let ok = await rm.add(scope: r.scope, streamId: r.streamId, channelName: r.channelName,
                                  title: r.title, start: r.start)
            if ok { report.remindersScheduled += 1 } else { denied = true; report.remindersNotScheduled += 1 }
        }

        // Account attivo del backup (solo se richiesto).
        // Il cambio account chiude le Impostazioni (RootView mostra "Connessione…"): lo fa BackupView dopo l'OK.
        if options.restoreAccounts, options.switchToBackupAccount, let a = file.accounts?.active,
           !(app.account.map { same($0, a) } ?? false) {
            report.pendingSwitch = a
        }

        report.restartAdvised = needsRestart
        return report
    }

    /// Regole di "Unisci". `nil` = nessuna regola: vince il valore del backup.
    private static func mergedValue(key: String, backup: BackupValue, local: BackupValue,
                                    localMeta: [String: ResumeMeta],
                                    backupMeta: [String: ResumeMeta]) -> BackupValue? {
        if key == BackupKeys.favorites || key.hasPrefix(BackupKeys.hiddenPrefix) {
            guard let a = local.stringArray, let b = backup.stringArray else { return nil }
            return .array(union(a, b).map { .string($0) })
        }
        if key.hasPrefix(BackupKeys.recentPrefix) {
            // I recenti di questo telefono restano in cima, poi quelli del backup.
            guard let a = local.stringArray, let b = backup.stringArray else { return nil }
            return .array(union(a, b).prefix(BackupKeys.maxRecentChannels).map { .string($0) })
        }
        if key.hasPrefix(BackupKeys.orderPrefix) {
            // Ordine già personalizzato qui: resta quello.
            guard let a = local.stringArray, !a.isEmpty else { return nil }
            return local
        }
        if key == BackupKeys.lastLiveChannel {
            guard let s = local.stringValue, !s.isEmpty else { return nil }
            return local
        }
        if key == BackupKeys.resume {
            guard let a = local.numberDict, let b = backup.numberDict else { return nil }
            // Stessa voce su entrambi: i secondi seguono la scheda più recente (come resumeMeta),
            // così la fila "Continua a guardare" e la ripresa del player coincidono.
            var m = a
            for id in Set(a.keys).union(b.keys) {
                if let lm = localMeta[id] {
                    // Se vince la scheda del backup, anche i secondi sono i suoi (nessuno = finito).
                    if let bm = backupMeta[id], newer(bm, than: lm) { m[id] = b[id] }
                } else if a[id] == nil || backupMeta[id] != nil {
                    m[id] = b[id] ?? a[id]
                }
            }
            return .dict(m.mapValues { .double($0) })
        }
        if key == BackupKeys.resumeMeta {
            let dec = JSONDecoder()
            guard let la = local.dataValue, let a = try? dec.decode([String: ResumeMeta].self, from: la),
                  let lb = backup.dataValue, let b = try? dec.decode([String: ResumeMeta].self, from: lb)
            else { return nil }
            // Stessa voce su entrambi: vince la visione più recente.
            let m = b.merging(a) { theirs, mine in newer(theirs, than: mine) ? theirs : mine }
            guard let data = try? JSONEncoder().encode(m) else { return nil }
            return .data(data)
        }
        if key.hasPrefix("pf.listOrder.") {
            guard let a = local.stringArray, let b = backup.stringArray else { return nil }
            return .array(union(a, b).map { .string($0) })
        }
        if key.hasPrefix("pf.likes.") {
            guard let a = local.numberDict, let b = backup.numberDict else { return nil }
            return .dict(b.merging(a) { _, mine in mine }.compactMapValues { v in Int(exactly: v).map { BackupValue.int($0) } })
        }
        if key.hasPrefix("pf.episodes.") {
            return mergedJSON(local, backup) { (mine: EpRef, theirs: EpRef) -> EpRef in
                var r = mine
                if r.next == nil { r.next = theirs.next }
                return r
            }
        }
        if key.hasPrefix("pf.dismissed.") {
            return mergedJSON(local, backup) { (mine: Date, theirs: Date) -> Date in max(mine, theirs) }
        }
        return nil
    }

    /// Unisce due dizionari salvati come JSON; `pick(questo telefono, backup)` quando la voce è in entrambi.
    private static func mergedJSON<T: Codable>(_ local: BackupValue, _ backup: BackupValue, pick: (T, T) -> T) -> BackupValue? {
        let dec = JSONDecoder()
        guard let la = local.dataValue, let a = try? dec.decode([String: T].self, from: la),
              let lb = backup.dataValue, let b = try? dec.decode([String: T].self, from: lb),
              let data = try? JSONEncoder().encode(a.merging(b) { mine, theirs in pick(mine, theirs) }) else { return nil }
        return .data(data)
    }

    /// Stesso id su due dispositivi: la scheda del backup sostituisce quella di qui?
    private static func newer(_ theirs: ResumeMeta, than mine: ResumeMeta) -> Bool {
        // Server diversi: è un altro video. Resta quello di qui, a meno che solo l'altro sia del server in uso.
        if let a = mine.scope, let b = theirs.scope, a != b { return b == AppState.current?.resumeScope }
        // Solo aperto e richiuso: non cancella una visione vera.
        func onlyOpened(_ m: ResumeMeta) -> Bool {
            if m.seconds >= 30 || m.seen == true { return false }
            return m.seen != nil || m.duration <= 0
        }
        if onlyOpened(theirs) != onlyOpened(mine) { return onlyOpened(mine) }
        return theirs.updatedAt > mine.updatedAt
    }

    private static func union(_ a: [String], _ b: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in a + b where !seen.contains(s) {
            seen.insert(s)
            out.append(s)
        }
        return out
    }

    /// I servizi che leggono le preferenze solo all'avvio: rileggile adesso.
    private static func syncServices() {
        let d = UserDefaults.standard
        let vpn = VPNMonitor.shared
        let mode = (d.object(forKey: "vpnCheckMode") as? Int).flatMap { VPNCheckMode(rawValue: $0) } ?? .off
        if vpn.mode != mode { vpn.mode = mode }
        let method = (d.object(forKey: "vpnActivationMethod") as? Int).flatMap { VPNActivationMethod(rawValue: $0) } ?? .shortcut
        if vpn.activationMethod != method { vpn.activationMethod = method }
        let shortcut = d.string(forKey: "vpnShortcutName") ?? VPNMonitor.defaultShortcutName
        if vpn.shortcutName != shortcut { vpn.shortcutName = shortcut }

        let rm = ReminderManager.shared
        let lead = d.object(forKey: BackupKeys.reminderLead) as? Int ?? 5
        let validLead = ReminderManager.leadOptions.contains(lead) ? lead : 5
        if rm.leadMinutes != validLead { rm.leadMinutes = validLead }
    }

    /// Scrive gli account nel Portachiavi. Restituisce quanti ne sono stati aggiunti/ripristinati.
    private static func restoreAccounts(_ b: BackupAccounts, merge: Bool, app: AppState) -> Int {
        var incoming: [XtreamAccount] = []
        var all = b.saved
        if let a = b.active { all.insert(a, at: 0) }
        for a in all where !a.server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          && !incoming.contains(where: { same($0, a) }) {
            incoming.append(a)
        }
        guard !incoming.isEmpty else { return 0 }

        var list: [XtreamAccount]
        var restored = 0
        if merge {
            list = app.savedAccounts
            for a in incoming where !list.contains(where: { same($0, a) }) {
                list.append(a)
                restored += 1
            }
        } else {
            list = incoming
            restored = incoming.count
            // L'account in uso resta nell'elenco anche se il backup non lo conosce.
            if let cur = app.account, !list.contains(where: { same($0, cur) }) { list.insert(cur, at: 0) }
        }
        if let data = try? JSONEncoder().encode(list) { Keychain.save(data, key: accountsKey) }
        return restored
    }
}

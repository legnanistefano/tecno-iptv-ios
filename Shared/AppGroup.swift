import Foundation

// >>> onda5-system
/// App Group condiviso tra l'app e l'estensione dei widget.
///
/// L'app è installata con PlumeImpactor: il gruppo dichiarato nelle entitlement
/// ("group.it.iptvremote.app") viene registrato come "group.it.iptvremote.app.<TEAMID>",
/// quindi il nome vero si legge a runtime dal profilo di provisioning incorporato
/// (embedded.mobileprovision del bundle corrente: per l'estensione è quello dell'appex).
///
/// Tutto degrada con grazia: senza App Group `identifier` e `containerURL` sono nil,
/// l'app funziona come prima e i widget mostrano le scorciatoie fisse.
enum AppGroup {

    /// Nome dichiarato nelle entitlement (IPTVRemote.entitlements / TecnoWidget.entitlements).
    static let declaredName = "group.it.iptvremote.app"

    /// Identificatore reale del gruppo (calcolato una sola volta), nil se non disponibile.
    static let identifier: String? = resolveIdentifier()

    /// Cartella condivisa del gruppo, nil se l'App Group non è disponibile.
    static var containerURL: URL? {
        guard let id = identifier else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }

    /// Preferenze condivise del gruppo (nil senza App Group).
    static var defaults: UserDefaults? {
        guard containerURL != nil, let id = identifier else { return nil }
        return UserDefaults(suiteName: id)
    }

    /// File dentro la cartella condivisa.
    static func fileURL(_ name: String) -> URL? {
        containerURL?.appendingPathComponent(name, isDirectory: false)
    }

    // MARK: - ricerca del gruppo

    private static func resolveIdentifier() -> String? {
        let groups = provisioningGroups()
        var candidates: [String] = []
        // 1) quello di Impactor: "group.it.iptvremote.app.<TEAMID>" (non il gruppo
        //    di default dell'estensione, "group.it.iptvremote.app.widget.<TEAMID>").
        //    Impactor può anche rinominare il bundle (it.iptvremote.app.<TEAMID>): allora i
        //    gruppi di default diventano "group.it.iptvremote.app.<TEAMID>.<TEAMID>" (app) e
        //    "group.it.iptvremote.app.<TEAMID>.widget.<TEAMID>" (widget). Quello condiviso è
        //    sempre il più corto (dichiarato + un solo suffisso): si sceglie quello, così app
        //    e widget usano lo stesso.
        let prefix = declaredName + "."
        let shared = groups
            .filter { $0.hasPrefix(prefix) && !$0.hasPrefix(declaredName + ".widget") }
            .filter { !$0.dropFirst(prefix.count).contains(".") }
            .sorted { $0.count < $1.count }
        if let g = shared.first { candidates.append(g) }
        if let g = groups.filter({ $0.hasPrefix(prefix) && !$0.contains(".widget") })
            .sorted(by: { $0.count < $1.count }).first, !candidates.contains(g) {
            candidates.append(g)
        }
        // 2) il nome dichiarato (firma con Xcode / account con il gruppo registrato così).
        if !candidates.contains(declaredName) { candidates.append(declaredName) }
        // 3) qualunque altro gruppo del profilo.
        for g in groups where !candidates.contains(g) { candidates.append(g) }

        let fm = FileManager.default
        for id in candidates where fm.containerURL(forSecurityApplicationGroupIdentifier: id) != nil {
            return id
        }
        return nil
    }

    /// Gruppi elencati nelle entitlement del profilo di provisioning incorporato.
    private static func provisioningGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return [] }
        // Il profilo è un messaggio CMS firmato: il plist è in chiaro al suo interno.
        let startMarker = Data("<?xml".utf8)
        let altStartMarker = Data("<plist".utf8)
        let endMarker = Data("</plist>".utf8)
        guard let start = data.range(of: startMarker) ?? data.range(of: altStartMarker),
              let end = data.range(of: endMarker, options: [], in: start.lowerBound..<data.endIndex) else { return [] }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let obj = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let dict = obj as? [String: Any],
              let ent = dict["Entitlements"] as? [String: Any] else { return [] }
        if let list = ent["com.apple.security.application-groups"] as? [String] { return list }
        if let one = ent["com.apple.security.application-groups"] as? String { return [one] }
        return []
    }
}
// <<< onda5-system

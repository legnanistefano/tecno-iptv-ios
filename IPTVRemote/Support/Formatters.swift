import Foundation

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let relativeFmt: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.unitsStyle = .full
        return f
    }()

    static func day(_ d: Date?) -> String { d.map { date.string(from: $0) } ?? "Illimitato" }

    /// "adesso", "5 minuti fa", "2 ore fa", "ieri"...
    static func ago(_ d: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(d) < 60 { return "adesso" }
        return relativeFmt.localizedString(for: d, relativeTo: now)
    }
    static func clock(_ d: Date) -> String { time.string(from: d) }
}

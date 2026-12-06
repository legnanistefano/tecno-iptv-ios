import Foundation

/// Un canale mostrato sul Watch (preferito o visto di recente).
struct WatchChannel: Identifiable, Equatable {
    let id: String        // streamId
    let name: String
    let icon: String?     // url del logo (facoltativa)
    let fav: Bool

    init?(_ dict: [String: Any]) {
        guard let id = dict["id"] as? String, let name = dict["name"] as? String else { return nil }
        self.id = id
        self.name = name
        self.icon = dict["icon"] as? String
        self.fav = (dict["fav"] as? Bool) ?? false
    }
}

/// Stato "ora in riproduzione" sull'iPhone.
struct WatchNowPlaying: Equatable {
    var active: Bool
    var title: String
    var playing: Bool
    var live: Bool
    var canNext: Bool
    var canPrev: Bool

    static let idle = WatchNowPlaying(active: false, title: "", playing: false,
                                      live: false, canNext: false, canPrev: false)

    init(active: Bool, title: String, playing: Bool, live: Bool, canNext: Bool, canPrev: Bool) {
        self.active = active; self.title = title; self.playing = playing
        self.live = live; self.canNext = canNext; self.canPrev = canPrev
    }

    init(_ dict: [String: Any]) {
        self.active = (dict["active"] as? Bool) ?? false
        self.title = (dict["title"] as? String) ?? ""
        self.playing = (dict["playing"] as? Bool) ?? false
        self.live = (dict["live"] as? Bool) ?? false
        self.canNext = (dict["canNext"] as? Bool) ?? false
        self.canPrev = (dict["canPrev"] as? Bool) ?? false
    }
}

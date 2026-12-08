import UIKit

/// Blocco automatico dello schermo (`isIdleTimerDisabled`) condiviso fra i lettori.
///
/// Ogni lettore (VLC a schermo intero, lettore di sistema AirPlay/PiP, multischermo)
/// dice se gli serve lo schermo acceso con una sua chiave: lo schermo resta acceso
/// finché almeno uno lo chiede. Così un lettore che si ferma non riaccende il blocco
/// mentre un altro sta ancora mostrando il video sull'iPhone, e viceversa.
@MainActor
enum ScreenWake {
    private static var holders = Set<String>()

    static func keepAwake(_ on: Bool, by holder: String) {
        if on { holders.insert(holder) } else { holders.remove(holder) }
        let disabled = !holders.isEmpty
        if UIApplication.shared.isIdleTimerDisabled != disabled {
            UIApplication.shared.isIdleTimerDisabled = disabled
        }
    }
}

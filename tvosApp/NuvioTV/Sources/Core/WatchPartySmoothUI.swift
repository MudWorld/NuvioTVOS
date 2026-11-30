import Foundation

/// WatchParty: lighter defaults so moving around the Apple TV interface feels smooth.
///
/// The heaviest work while navigating is done by effects that start on every focus change: a trailer that begins
/// playing behind the focused card (video decoding while the remote is moving), the full-screen backdrop that is
/// swapped for each focused poster (a large image decode), and the Liquid Glass card material (blur on every card).
/// They are switched off once per profile; each stays an ordinary toggle in Settings, so the user can turn any of
/// them on again and that choice is kept.
enum WatchPartySmoothUI {
    private static let flag = "watchparty.smoothUI.v1"

    static func applyOnce(to store: UserDefaults) {
        guard !store.bool(forKey: flag) else { return }
        store.set(true, forKey: flag)
        store.set(false, forKey: SettingsKey.trailersEnabled)
        store.set(false, forKey: SettingsKey.backgroundTrailersEnabled)
        store.set(false, forKey: SettingsKey.focusedPosterBackdropEnabled)
        store.set(false, forKey: SettingsKey.liquidGlassCards)
    }
}

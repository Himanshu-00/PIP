/// Offline Mode (menu bar): when on, Pip makes no internet requests at all —
/// no web search or page reading, no model, voice or photo-model downloads,
/// no song lookup or album artwork, no speech-model download. Each place
/// that reaches the network checks `Offline.isOn` first.
import Foundation

enum Offline {
    private static let key = "offlineMode"

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// What tools say back when they would have needed the internet.
    static let sentence = "Offline Mode is on, so I can't use the internet. It can be turned off in the menu bar."
}

import Foundation
import Observation

/// Was sich das Fenster-Gerüst merkt: ob das neue Design an ist und welche Bereiche sichtbar sind.
@MainActor @Observable
final class ToMeShellState {
    /// Neues Design, ab Version 1.5.0 Standard. `-toMeNewDesign NO` oder die Einstellungen führen zum alten zurück.
    var usesNewDesign: Bool { didSet { defaults.set(usesNewDesign, forKey: Key.newDesign) } }
    var showsSidebar: Bool { didSet { defaults.set(showsSidebar, forKey: Key.sidebar) } }
    var showsInspector: Bool { didSet { defaults.set(showsInspector, forKey: Key.inspector) } }

    enum Key {
        static let newDesign = "toMeNewDesign"
        static let sidebar = "toMeShowsSidebar"
        static let inspector = "toMeShowsInspector"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // `bool(forKey:)` versteht auch das „NO“ eines Startparameters.
        usesNewDesign = defaults.object(forKey: Key.newDesign) == nil || defaults.bool(forKey: Key.newDesign)
        showsSidebar = defaults.object(forKey: Key.sidebar) == nil || defaults.bool(forKey: Key.sidebar)
        showsInspector = defaults.object(forKey: Key.inspector) == nil || defaults.bool(forKey: Key.inspector)
    }
}

import DocKit
import Foundation

/// Gemerkte Sprachwahl. Ohne Wahl gilt die erste bevorzugte Sprache von macOS: Deutsch oder sonst Englisch.
/// Eine Änderung wirkt beim nächsten Start.
public struct LanguageSetting {
    private static let key = "language"
    /// Danach richtet sich macOS beim nächsten Start bei Dialogen und Menüs, die nicht aus der App stammen.
    private static let systemKey = "AppleLanguages"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Die gewählte Sprache, `nil` für „Wie System“.
    public var choice: AppLanguage? {
        get { defaults.string(forKey: Self.key).flatMap(AppLanguage.init(rawValue:)) }
        nonmutating set {
            guard newValue != choice else { return }
            if let newValue {
                defaults.set(newValue.rawValue, forKey: Self.key)
                defaults.set([newValue.rawValue], forKey: Self.systemKey)
            } else {
                defaults.removeObject(forKey: Self.key)
                defaults.removeObject(forKey: Self.systemKey)
            }
        }
    }

    /// Die Sprache, mit der die App startet.
    public var effective: AppLanguage { effective(preferred: Locale.preferredLanguages) }

    public func effective(preferred: [String]) -> AppLanguage { choice ?? .systemDefault(preferred: preferred) }
}

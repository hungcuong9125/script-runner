import AppKit

/// App-wide Light/Dark preference. `.system` follows the Mac's appearance
/// setting; setting `NSApplication.appearance` covers every window including
/// the menu bar extra.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// nil means no override, so the app follows the system appearance.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    static let storageKey = "appAppearance"

    static func resolve(rawValue: String?) -> AppAppearance {
        guard let rawValue else { return .system }
        return AppAppearance(rawValue: rawValue) ?? .system
    }

    static func current() -> AppAppearance {
        resolve(rawValue: UserDefaults.standard.string(forKey: storageKey))
    }

    static func apply(_ mode: AppAppearance) {
        NSApplication.shared.appearance = mode.nsAppearance
    }
}

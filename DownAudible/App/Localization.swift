import Foundation

/// Only the application domain is changed. Removing the override restores the
/// user's ordered system languages, including for native menus and panels.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, us = "en-US", uk = "en-GB", french = "fr", spanish = "es", german = "de", italian = "it"
    case brazilianPortuguese = "pt-BR", europeanPortuguese = "pt-PT", japanese = "ja", dutch = "nl"
    case polish = "pl", swedish = "sv", danish = "da", norwegianBokmal = "nb"

    var id: Self { self }

    var name: String {
        switch self {
        case .system: tr("Follow system language")
        case .us: "English (US)"
        case .uk: "English (UK)"
        case .french: "Français"
        case .spanish: "Español"
        case .german: "Deutsch"
        case .italian: "Italiano"
        case .brazilianPortuguese: "Português (Brasil)"
        case .europeanPortuguese: "Português (Portugal)"
        case .japanese: "日本語"
        case .dutch: "Nederlands"
        case .polish: "Polski"
        case .swedish: "Svenska"
        case .danish: "Dansk"
        case .norwegianBokmal: "Norsk bokmål"
        }
    }

    static func match(_ preferences: [String]) -> Self {
        for preference in preferences {
            let parts = preference.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
            switch parts.first {
            case "en": return parts.contains("gb") ? .uk : .us
            case "pt": return parts.count == 1 || parts.contains("br") ? .brazilianPortuguese : .europeanPortuguese
            case "no": return .norwegianBokmal
            default:
                if let code = parts.first, let language = Self(rawValue: String(code)), language != .system {
                    return language
                }
            }
        }
        return .us
    }

    static var preference: Self {
        get {
            guard let id = Bundle.main.bundleIdentifier,
                  let languages = UserDefaults.standard.persistentDomain(forName: id)?["AppleLanguages"] as? [String],
                  let first = languages.first else { return .system }
            return match([first])
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages")
            }
        }
    }

    // Freeze at launch so changing a preference never mixes languages mid-task.
    #if HELP_SCREENSHOTS
    static let current = match([ProcessInfo.processInfo.environment["DOWNAUDIBLE_CAPTURE_LANGUAGE"] ?? "en-GB"])
    #else
    static let current = match(Locale.preferredLanguages)
    #endif
    static let messages: [String: String] = {
        guard let url = Bundle.main.url(forResource: current.rawValue, withExtension: "json", subdirectory: "locales"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
}

/// Arguments are substituted once, in the translator's order. Never reinterpret
/// braces or percent signs in book titles, file paths or user-defined names.
func tr(_ key: String, _ arguments: Any...) -> String {
    let text = AppLanguage.messages[key] ?? key
    guard !arguments.isEmpty else { return text }
    return text.replacing(/\{([0-9]+)\}/) { match in
        guard let index = Int(match.1), arguments.indices.contains(index) else { return String(match.0) }
        return String(describing: arguments[index])
    }
}

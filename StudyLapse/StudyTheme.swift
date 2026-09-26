import SwiftUI

enum StudyTheme {
    static let defaultAccent = Color(red: 0.97, green: 0.47, blue: 0.62)
    static var activeThemeColor: String {
        get { UserDefaults.standard.string(forKey: "activeProfileThemeColor") ?? ProfileThemeColor.rose.rawValue }
        set { UserDefaults.standard.set(ProfileThemeColor.normalized(newValue), forKey: "activeProfileThemeColor") }
    }

    static var accent: Color {
        switch ProfileThemeColor(rawValue: activeThemeColor) ?? .rose {
        case .rose: return defaultAccent
        case .peach: return Color(red: 0.93, green: 0.47, blue: 0.18)
        case .sky: return Color(red: 0.27, green: 0.62, blue: 0.90)
        case .sun: return Color(red: 0.88, green: 0.62, blue: 0.12)
        case .mint: return Color(red: 0.22, green: 0.64, blue: 0.45)
        case .lavender: return Color(red: 0.53, green: 0.42, blue: 0.83)
        }
    }
    static var accentSoft: Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.23, green: 0.12, blue: 0.17, alpha: 1)
            }
            return UIColor(red: 1.0, green: 0.94, blue: 0.95, alpha: 1)
        })
    }
    static var backgroundColor: Color {
        Color(uiColor: UIColor { traits in
            guard traits.userInterfaceStyle != .dark else {
                return UIColor(red: 0.075, green: 0.08, blue: 0.10, alpha: 1)
            }
            return UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        })
    }
    static var pageBackground: Color { backgroundColor }
    static var surface: Color { adaptiveColor(light: .white, dark: .secondarySystemBackground) }
    static var controlBackground: Color { adaptiveColor(light: .white, dark: .tertiarySystemBackground) }
    static var cardFallback: Color { adaptiveColor(light: .white, dark: .secondarySystemBackground) }
    static var cardStroke: Color { Color.primary.opacity(0.12) }
    static var neutralSurface: Color { adaptiveColor(light: .white, dark: .systemGray6) }
    static var neutralStroke: Color { Color(uiColor: .separator).opacity(0.55) }

    private static func adaptiveColor(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

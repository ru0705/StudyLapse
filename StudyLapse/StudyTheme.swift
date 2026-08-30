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
    static var backgroundColors: [Color] {
        switch ProfileThemeColor(rawValue: activeThemeColor) ?? .rose {
        case .rose: return [Color(red: 1.0, green: 0.92, blue: 0.95), Color(red: 1.0, green: 0.97, blue: 0.94)]
        case .peach: return [Color(red: 1.0, green: 0.93, blue: 0.86), Color(red: 1.0, green: 0.98, blue: 0.94)]
        case .sky: return [Color(red: 0.87, green: 0.95, blue: 1.0), Color(red: 0.96, green: 0.99, blue: 1.0)]
        case .sun: return [Color(red: 1.0, green: 0.96, blue: 0.79), Color(red: 1.0, green: 0.99, blue: 0.93)]
        case .mint: return [Color(red: 0.86, green: 0.97, blue: 0.90), Color(red: 0.96, green: 1.0, blue: 0.96)]
        case .lavender: return [Color(red: 0.92, green: 0.89, blue: 1.0), Color(red: 0.98, green: 0.96, blue: 1.0)]
        }
    }
    static var backgroundColor: Color {
        Color(uiColor: UIColor { traits in
            guard traits.userInterfaceStyle != .dark else {
                return UIColor(red: 0.075, green: 0.08, blue: 0.10, alpha: 1)
            }
            switch ProfileThemeColor(rawValue: activeThemeColor) ?? .rose {
            case .rose: return UIColor(red: 1.0, green: 0.92, blue: 0.95, alpha: 1)
            case .peach: return UIColor(red: 1.0, green: 0.93, blue: 0.86, alpha: 1)
            case .sky: return UIColor(red: 0.87, green: 0.95, blue: 1.0, alpha: 1)
            case .sun: return UIColor(red: 1.0, green: 0.96, blue: 0.79, alpha: 1)
            case .mint: return UIColor(red: 0.86, green: 0.97, blue: 0.90, alpha: 1)
            case .lavender: return UIColor(red: 0.92, green: 0.89, blue: 1.0, alpha: 1)
            }
        })
    }
    static var pageBackground: Color { Color(uiColor: .systemBackground) }
    static var surface: Color { Color(uiColor: .secondarySystemBackground) }
    static var controlBackground: Color { Color(uiColor: .tertiarySystemBackground).opacity(0.9) }
    static var cardFallback: Color { Color(uiColor: .secondarySystemBackground).opacity(0.96) }
    static var cardStroke: Color { Color.primary.opacity(0.12) }
    static var backgroundHighlight: Color { Color(uiColor: .white).opacity(0.18) }
    static var neutralSurface: Color { Color(uiColor: .systemGray6) }
    static var neutralStroke: Color { Color(uiColor: .separator).opacity(0.55) }
}

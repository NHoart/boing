import SwiftUI
import UIKit

/// Every surface follows the system appearance: light in light mode, dark in
/// dark mode. Only the blue dot keeps its colour in both.
enum BoingPalette {
    static let dotHighlight = Color(hex: 0x9CBCFF)
    static let dotMid = Color(hex: 0x2F63F0)
    static let dotEdge = Color(hex: 0x12308F)
    static let dotShadow = Color(hex: 0x1B3FD0)
    static let online = Color(hex: 0x2FC57A)

    static var ink: Color { dynamic(0x0A1222, 0xF4F7FF) }
    static var inkMuted: Color { dynamic(0x5C6678, 0x9099AD) }
    static var hairline: Color { dynamic(0x0A1222, 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.12) }
    static var pill: Color { dynamic(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.66, darkAlpha: 0.07) }
    static var card: Color { dynamic(0xFFFFFF, 0x141B28, lightAlpha: 0.9, darkAlpha: 0.92) }
    static var buttonPlate: Color { dynamic(0xE4E8EF, 0x1A2230) }
    static var backdropTop: Color { dynamic(0xF7FAFF, 0x06080F) }
    static var backdropBottom: Color { dynamic(0xE5EDFF, 0x0B1020) }
    static var glow: Color { dynamic(0x2F63F0, 0x3A72FF, lightAlpha: 0.16, darkAlpha: 0.36) }
    static var contactShadow: Color { dynamic(0x0A1222, 0x000000, lightAlpha: 0.24, darkAlpha: 0.55) }
    static var socketEdge: Color { dynamic(0x0A1222, 0x000000, lightAlpha: 0.5, darkAlpha: 0.55) }

    static func dynamic(
        _ light: UInt32,
        _ dark: UInt32,
        lightAlpha: Double = 1,
        darkAlpha: Double = 1
    ) -> Color {
        Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            return UIColor(hex: isDark ? dark : light).withAlphaComponent(isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(UIColor(hex: hex).withAlphaComponent(opacity))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

import AppKit
import SwiftUI

extension ShapeStyle where Self == Color {
    /// Orange for words that warn. The system orange is fine on a dark
    /// window but only 2.3:1 on a light one, too faint to read as text, so
    /// light mode gets a deeper orange (about 5:1 on white). Symbols and
    /// borders can keep the system orange.
    static var caution: Color {
        Color(nsColor: NSColor(name: "caution") { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? .systemOrange
                : NSColor(srgbRed: 0.71, green: 0.33, blue: 0.04, alpha: 1)
        })
    }

    /// Red for words about what is about to be lost. The system red is under
    /// 4.5:1 as small text on a light window.
    static var urgent: Color { shade("urgent", light: (0.70, 0.14, 0.11), dark: (1, 0.54, 0.51)) }

    /// Gray for small words that are there to be read. The system's secondary
    /// is under 4.5:1 on a light window.
    static var quiet: Color { Color(nsColor: .quiet) }

    /// Behind a row with something about to be lost.
    static var urgentTint: Color { shade("urgentTint", light: (0.99, 0.92, 0.92), dark: (0.24, 0.13, 0.14)) }

    /// Green for what has been handed off.
    static var done: Color { shade("done", light: (0.11, 0.42, 0.21), dark: (0.44, 0.84, 0.56)) }

    /// Green for the word to begin, seen from the side while looking at the call.
    static var go: Color { shade("go", light: (0.11, 0.48, 0.20), dark: (0.20, 0.84, 0.29)) }

    private static func shade(_ name: String, light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: name) { appearance in
            let (red, green, blue) = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        })
    }
}

extension NSColor {
    /// ``SwiftUI/ShapeStyle/quiet``, stronger still with Increase Contrast.
    static let quiet = NSColor(name: "quiet") { appearance in
        let gray: (CGFloat, CGFloat, CGFloat) = switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
        case .darkAqua: (0.71, 0.71, 0.73)
        case .accessibilityHighContrastAqua: (0.23, 0.23, 0.25)
        case .accessibilityHighContrastDarkAqua: (0.85, 0.85, 0.87)
        default: (0.34, 0.34, 0.36)
        }
        return NSColor(srgbRed: gray.0, green: gray.1, blue: gray.2, alpha: 1)
    }
}

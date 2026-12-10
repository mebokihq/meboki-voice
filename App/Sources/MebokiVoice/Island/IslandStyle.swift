// The island's tokens, trimmed from mebokihq/meboki `App/Sources/Meboki/Design/Tokens.swift` (DS hud colors,
// brand gradient, island motion and shadow). Stage 3 brings the full design tokens; these move there then.
import AppKit
import SwiftUI

enum IslandStyle {
    // Colors (Meboki §2.2 HUD; the canvas's Island artboard).
    static let fill = Color(nsColor: .init(srgbRed: 0x0D / 255, green: 0x0C / 255, blue: 0x10 / 255, alpha: 1))
    static let text = Color(nsColor: .init(srgbRed: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255, alpha: 1))
    static let secondary = Color(nsColor: .init(srgbRed: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.6))
    static let kbd = Color.white.opacity(0.14)
    static let ring = Color.white.opacity(0.08)
    static let ringHigh = Color.white.opacity(0.42)
    static let info = Color(nsColor: .init(srgbRed: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.3))
    static let ok = Color(nsColor: .init(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1))
    static let warning = Color(nsColor: .init(srgbRed: 1, green: 0x9F / 255, blue: 0x0A / 255, alpha: 1))
    /// Brand coral on the dark island (`--brand` dark) and its orange partner.
    static let brand = Color(nsColor: .init(srgbRed: 1, green: 0x5C / 255, blue: 0x85 / 255, alpha: 1))
    static let brand2 = Color(nsColor: .init(srgbRed: 1, green: 0x9A / 255, blue: 0x55 / 255, alpha: 1))
    /// The pill button's gradient (#FF8A3D → #FF3D6E, 135°).
    static let pill = LinearGradient(
        colors: [Color(nsColor: .init(srgbRed: 1, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1)),
                 Color(nsColor: .init(srgbRed: 1, green: 0x3D / 255, blue: 0x6E / 255, alpha: 1))],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    /// The wave bars' gradient, top to bottom.
    static let wave = LinearGradient(colors: [brand2, brand], startPoint: .top, endPoint: .bottom)

    // Sizes (Meboki §5.6: radius 26, min height 48, width 380…580).
    static let radius: CGFloat = 26
    static let minWidth: CGFloat = 380
    static let maxWidth: CGFloat = 580
    /// Room around the capsule for its shadow (0 18 40 -12 → about 30 down, 28 to the sides).
    static let inset = EdgeInsets(top: 16, leading: 30, bottom: 44, trailing: 30)

    // Motion.
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// `islandIn`: cubic-bezier(.2, 1.3, .4, 1), 0.45 s; a fade with Reduce Motion.
    static var appear: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.2, 1.3, 0.4, 1, duration: 0.45)
    }
    /// A state change inside the island (width and row swap).
    static var change: Animation { .timingCurve(0.3, 1.1, 0.4, 1, duration: 0.32) }
}

/// Keycap on the dark island: 11 pt medium, padding 3 × 6, radius 5, 14 % white.
struct IslandKbd: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(IslandStyle.text)
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(IslandStyle.kbd))
            .accessibilityHidden(true)
    }
}

/// The opaque capsule with its 0.5 pt ring (brighter with Increase Contrast) and shadow.
struct IslandBackground: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IslandStyle.radius, style: .continuous)
        shape.fill(IslandStyle.fill)
            .overlay(shape.strokeBorder(contrast == .increased ? IslandStyle.ringHigh : IslandStyle.ring, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.55), radius: 20, x: 0, y: 18)
    }
}

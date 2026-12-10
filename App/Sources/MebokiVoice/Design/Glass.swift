// Copied from mebokihq/meboki (App/Sources/Meboki/Design/Glass.swift), trimmed: no popup-opacity setting, and the
// island's capsule (stage 2's `IslandBackground`) lives here now.
import AppKit
import SwiftUI

/// `NSVisualEffectView` for SwiftUI. Panels use `.behindWindow` so they blur the desktop and the app below.
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.state = .active
        v.isEmphasized = false
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blending
        // Follow the SwiftUI color scheme, so a view forced to light or dark gets a matching material.
        v.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
    }
}

extension EnvironmentValues {
    /// Blending mode for every `GlassBackground` below (a toast inside the Settings window uses `.withinWindow`).
    @Entry var dsGlassBlending: NSVisualEffectView.BlendingMode = .behindWindow
}

/// Glass material (Meboki §2.2): blur, a tint fill, a 0.5 pt `edge` outline and a 1 pt `glassHighlight` inner top
/// edge. With Increase Contrast or Reduce Transparency it becomes a solid `window` fill.
struct GlassBackground<S: Shape>: View {
    let shape: S
    var tint: Color = DS.glass
    var highlight = true
    @Environment(\.dsGlassBlending) private var blending
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if contrast.isIncreased {
            shape.fill(DS.window).overlay(shape.stroke(DS.separatorHigh, lineWidth: 1))
        } else if reduceTransparency {
            shape.fill(DS.window).overlay(shape.stroke(DS.edge, lineWidth: 1))
        } else {
            ZStack {
                VisualEffectBlur(material: .popover, blending: blending).clipShape(shape)
                shape.fill(tint)
                if highlight { InnerTopHighlight(shape: shape, color: DS.glassHighlight) }
            }
            // A centered 1 pt stroke puts 0.5 pt outside the shape, like CSS `0 0 0 .5px`.
            .overlay(shape.stroke(DS.edge, lineWidth: 1))
        }
    }
}

/// A hairline between sections: 0.5 pt `separator`, or 1 pt `separatorHigh` with Increase Contrast.
struct DSSeparator: View {
    var color: Color = DS.separator
    var highColor: Color = DS.separatorHigh
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle().fill(contrast.isIncreased ? highColor : color).frame(height: contrast.isIncreased ? 1 : 0.5)
    }
}

/// CSS `inset 0 1px 0 color`: the shape minus itself shifted down 1 pt, which leaves a thin crescent at the top.
struct InnerTopHighlight<S: Shape>: View {
    let shape: S
    let color: Color
    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size)
            let outer = shape.path(in: rect)
            let inner = shape.path(in: rect.offsetBy(dx: 0, dy: 1))
            outer.subtracting(inner).fill(color)
        }
        .allowsHitTesting(false)
    }
}

/// The island's opaque capsule (`hud`) with its 0.5 pt ring (brighter with Increase Contrast) and shadow.
struct IslandBackground: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.island, style: .continuous)
        shape.fill(DS.hud)
            .overlay(shape.strokeBorder(contrast.isIncreased ? DS.hudRingHigh : DS.hudRing, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.55), radius: 20, x: 0, y: 18)
    }
}

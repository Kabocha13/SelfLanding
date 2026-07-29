import SwiftUI

enum Theme {
    static let bg = Color(red: 0.04, green: 0.05, blue: 0.07)
    static let panel = Color(red: 0.10, green: 0.12, blue: 0.15)
    static let panelBorder = Color.white.opacity(0.10)
    static let accent = Color(red: 0.35, green: 0.92, blue: 0.55)
    static let magenta = Color(red: 1.0, green: 0.40, blue: 0.95)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.15)
    static let alertRed = Color(red: 1.0, green: 0.28, blue: 0.28)
    static let cyan = Color(red: 0.45, green: 0.85, blue: 1.0)
    static let sky = Color(red: 0.10, green: 0.40, blue: 0.74)
    static let ground = Color(red: 0.42, green: 0.27, blue: 0.11)

    // MARK: - Cockpit palette

    static let cockpitDash = Color(red: 0.06, green: 0.07, blue: 0.09)
    static let instrumentFace = Color(red: 0.02, green: 0.025, blue: 0.035)
    static let bezel = Color(red: 0.20, green: 0.21, blue: 0.24)
    static let bezelInner = Color(red: 0.11, green: 0.12, blue: 0.14)
    static let yokeFace = Color(red: 0.19, green: 0.20, blue: 0.22)
    static let lcdGreen = Color(red: 0.25, green: 0.95, blue: 0.55)
    static let lcdAmber = Color(red: 1.0, green: 0.78, blue: 0.22)

    // MARK: - Typography (cockpit / instrument)

    static let largeTitle = Font.system(.largeTitle, design: .monospaced, weight: .heavy)
    static let title = Font.system(.title, design: .monospaced, weight: .bold)
    static let title2 = Font.system(.title2, design: .monospaced, weight: .bold)
    static let title3 = Font.system(.title3, design: .monospaced, weight: .semibold)
    static let headline = Font.system(.headline, design: .monospaced, weight: .semibold)
    static let subheadline = Font.system(.subheadline, design: .monospaced)
    static let body = Font.system(.body, design: .monospaced)
    static let callout = Font.system(.callout, design: .monospaced)
    static let footnote = Font.system(.footnote, design: .monospaced)
    static let caption = Font.system(.caption, design: .monospaced)
    static let caption2 = Font.system(.caption2, design: .monospaced)

    /// App title, call signs, large headings
    static func display(_ size: CGFloat, weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Numeric readouts and instrument labels
    static func instrument(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// ATC-style section labels
    static func label(_ size: CGFloat = 11, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        instrument(size, weight: weight)
    }
}

struct PanelBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.panelBorder, lineWidth: 1))
    }
}

extension View {
    func panelStyle() -> some View { modifier(PanelBackground()) }

    /// Dark instrument bezel with recessed face.
    func cockpitBezel(cornerRadius: CGFloat = 6, face: Color = Theme.instrumentFace) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(face)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Theme.bezel, lineWidth: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius - 2, style: .continuous)
                .stroke(Theme.bezelInner, lineWidth: 1)
                .padding(2)
        )
        .shadow(color: .black.opacity(0.45), radius: 4, x: 0, y: 2)
    }

    /// Cockpit default typography with tabular digits for instrument readouts.
    func cockpitStyle() -> some View {
        font(Theme.body)
            .monospacedDigit()
    }
}

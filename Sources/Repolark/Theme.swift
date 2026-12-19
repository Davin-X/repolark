import AppKit
import SwiftUI

// The look shared by the menu, the dashboard and Settings. Blue is for what you can click or have selected.
// Red, yellow and green only ever mean status. Everything else is grey. The coral stays in the app icon.

private extension NSColor {
    static func hex(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func themed(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? hex(dark) : hex(light) }
    }
}

extension Font {
    static let rlMeta = Font.system(size: 14)
    static let rlBody = Font.system(size: 15)
    static let rlHeading = Font.system(size: 16, weight: .semibold)
}

extension Color {
    static let rlAccent = Color(nsColor: .themed(light: 0x0959BE, dark: 0x78B8FF))
    /// Text on an accent fill.
    static let rlOnAccent = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x04162E))
    static let rlBackground = Color(nsColor: .themed(light: 0xF1F4F9, dark: 0x14171D))
    static let rlMuted = Color(nsColor: .themed(light: 0x49586D, dark: 0xBCC7D9))
    static let rlDanger = Color(nsColor: .themed(light: 0xB42336, dark: 0xFF858F))
    /// A step lighter than the window, so cards sit on it rather than sink into it.
    static let rlSurface = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x20252E))
    static let rlGood = Color(nsColor: .themed(light: 0x096B49, dark: 0x34D399))
    static let rlWarning = Color(nsColor: .themed(light: 0x805100, dark: 0xF5C542))
}

extension View {
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(Color.rlSurface)
            .clipShape(shape)
            .overlay(shape.stroke(Color.rlMuted.opacity(0.19), lineWidth: 1))
    }
}

/// A symbol on a rounded square of its own colour.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

/// Keep link contrast consistent across AppKit and SwiftUI controls.
struct DashboardLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.rlAccent)
            .underline(configuration.isPressed)
    }
}

/// The system's prominent style draws white text, which is hard to read on the light blue of dark mode.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    /// Grey, for the button beside the main one: same size and corners.
    var isQuiet = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.rlMeta.weight(.semibold))
            .foregroundStyle(isQuiet ? Color.primary : Color.rlOnAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isQuiet ? Color.rlMuted.opacity(0.13) : Color.rlAccent, in: shape)
            .contentShape(.focusEffect, shape)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
    }
}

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

extension Color {
    static let rlAccent = Color(nsColor: .themed(light: 0x0066CC, dark: 0x4DA3FF))
    /// Text on an accent fill.
    static let rlOnAccent = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x04162E))
    static let rlBackground = Color(nsColor: .windowBackgroundColor)
    /// A step lighter than the window, so cards sit on it rather than sink into it.
    static let rlSurface = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.055) : .white
    })
    static let rlGood = Color(nsColor: .themed(light: 0x128A5B, dark: 0x34D399))
    static let rlWarning = Color(nsColor: .themed(light: 0xB27B00, dark: 0xF5C542))
}

extension View {
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(Color.rlSurface)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.09), lineWidth: 1))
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

/// The system's prominent style draws white text, which is hard to read on the light blue of dark mode.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    /// Grey, for the button beside the main one: same size and corners.
    var isQuiet = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(isQuiet ? Color.primary : Color.rlOnAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isQuiet ? Color.primary.opacity(0.1) : Color.rlAccent, in: shape)
            .contentShape(.focusEffect, shape)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
    }
}

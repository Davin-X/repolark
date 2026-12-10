import AppKit
import SwiftUI

// The look shared by the menu, the dashboard and Settings. Colours come from the app icon.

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
    /// The bird's coral.
    static let rlAccent = Color(nsColor: .themed(light: 0xC2461F, dark: 0xFF8552))
    /// Text on an accent fill.
    static let rlOnAccent = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x2A0E04))
    static let rlBackground = Color(nsColor: .themed(light: 0xF4F6F7, dark: 0x11181B))
    static let rlSurface = Color(nsColor: .themed(light: 0xFFFFFF, dark: 0x1B2428))
    static let rlGood = Color(nsColor: .themed(light: 0x128A5B, dark: 0x34D399))
    /// Yellow, not orange, so a warning is never mistaken for the accent.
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
    /// White on solid colour, for the sidebar.
    var isSolid = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(isSolid ? Color.white : color)
            .frame(width: size, height: size)
            .background(isSolid ? color : color.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

/// The system's prominent style draws white text, which is hard to read on the light coral of dark mode.
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Color.rlOnAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.rlAccent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

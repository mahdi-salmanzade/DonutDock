import SwiftUI

// Liquid Glass on macOS 26 and later, and something plainer before that. The regular kind of glass is as clear or as tinted as the
// user has set it in System Settings.

extension View {
    /// For what floats over the screen. The clear kind of glass looks livelier over a wallpaper, but over a white page it can't be
    /// seen at all.
    @ViewBuilder func glass(in shape: some Shape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.25), lineWidth: 1))
        }
    }

    /// For what's in a window. There's nothing behind that to shine through, so older versions of macOS just get the color.
    @ViewBuilder func glass(_ tint: Color, in shape: some Shape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint), in: shape)
        } else {
            background(tint, in: shape)
        }
    }

    @ViewBuilder func glassButton(isProminent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if isProminent {
                buttonStyle(.glassProminent).buttonBorderShape(.capsule)
            } else {
                buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else {
            if isProminent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

extension ShapeStyle where Self == Color {
    /// For less important text on glass, where macOS's own secondary color is hard to read.
    static var quiet: Color { .primary.opacity(0.8) }
}

/// Lets neighbouring pieces of Liquid Glass be drawn together.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

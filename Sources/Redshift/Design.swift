import SwiftUI

/*
  Native colours only: the palette comes from the system so the app follows the
  user's appearance setting and accent automatically instead of a custom theme.
*/
extension Color {
    static var card = Color(nsColor: .controlBackgroundColor)
    static var ink = Color(nsColor: .labelColor)
    static var muted = Color(nsColor: .secondaryLabelColor)
    static var faint = Color(nsColor: .tertiaryLabelColor)
    static var hairline = Color(nsColor: .separatorColor)
    static var accent = Color(nsColor: .systemBlue)
    static var warn = Color(nsColor: .systemOrange)
    static var danger = Color(nsColor: .systemRed)
    static var good = Color(nsColor: .systemGreen)
}

/*
  A glass surface. On macOS 26 and later it uses the system Liquid Glass effect
  when the SDK provides it. On older macOS versions it falls back to a thin
  material with a soft border and shadow, which keeps the same look.
*/
struct GlassBackground<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.18), radius: 18, y: 8)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(GlassBackground(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }
}

/// Soft backdrop behind the glass so the material has something to lift off.
struct Backdrop: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(colors: [Color.accent.opacity(0.28), Color.clear],
                           center: .topLeading, startRadius: 20, endRadius: 620)
            RadialGradient(colors: [Color.purple.opacity(0.18), Color.clear],
                           center: .bottomTrailing, startRadius: 20, endRadius: 640)
        }
        .ignoresSafeArea()
    }
}

struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(Color.muted) }
}

/// Small uppercase title above a group of controls.
struct PanelTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(Color.muted)
    }
}

/// A small rounded glass label for metadata.
struct Chip: View {
    let text: String
    let icon: String?

    init(_ text: String, icon: String? = nil) {
        self.text = text
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.caption2)
            }
            Text(text).font(.caption).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(Color.ink)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5))
    }
}

/// A large tile for a preset speed-up factor.
struct FactorTile: View {
    let value: Int
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("\(value)×")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(stroke, lineWidth: selected ? 1.5 : 1))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var fill: Color {
        if selected { return Color.accent.opacity(0.25) }
        return Color.white.opacity(hovering ? 0.12 : 0.05)
    }

    private var stroke: Color {
        selected ? Color.accent : Color.white.opacity(0.16)
    }
}

/// A tile for one of the three modes: Smooth, Sharpen, Both.
struct ModeTile: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(stroke, lineWidth: selected ? 1.5 : 1))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var fill: Color {
        if selected { return Color.accent.opacity(0.25) }
        return Color.white.opacity(hovering ? 0.12 : 0.05)
    }

    private var stroke: Color {
        selected ? Color.accent : Color.white.opacity(0.16)
    }
}

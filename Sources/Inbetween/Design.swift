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

func section<C: View>(_ title: String, _ content: C) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        Text(title).font(.headline)
        content
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .glassCard()
}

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

struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(Color.muted) }
}

func section<C: View>(_ title: String, _ content: C) -> some View {
    VStack(alignment: .leading, spacing: 10) {
        Text(title).font(.headline)
        content
    }
    .padding(16)
    .background(Color.card)
    .border(Color.hairline)
}

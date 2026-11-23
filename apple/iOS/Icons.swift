import SwiftUI

/// The few icons that are Monolith's own on the web (src/components/icons.tsx): Listen, the ⋯ menu, the Vault and the Monolith mark (the assistant).
/// Same drawings here, as template images, so every device shows the same marks. Everything else is an SF Symbol.
enum Icon {
    static var more: Image { Image("mono.more") }
    static var listen: Image { Image("mono.listen") }
    static var vault: Image { Image("mono.vault") }
    /// The assistant: the app icon in one colour (a tile with the slab cut out), never a sparkle.
    static var mark: Image { Image("mono.mark") }

    /// An SF Symbol by name, or one of these by its asset name ("mono.mark"), for rows that take a symbol string.
    static func named(_ name: String) -> Image { name.hasPrefix("mono.") ? Image(name) : Image(systemName: name) }
}

/// The Monolith mark at a given height, for places sized by a font (chips, pills).
struct MarkIcon: View {
    var size: CGFloat = 16
    var body: some View { Icon.mark.resizable().scaledToFit().frame(width: size, height: size) }
}

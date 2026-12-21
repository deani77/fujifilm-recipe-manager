import AppKit
import SwiftUI

/// Presentation-only palette. Native controls retain their roles and accessibility.
enum RecipeTheme {
    static let turquoise = color(0x08E8DE)
    static let pink = color(0xF208B8)
    static let aqua = color(0x82CFCB)
    static let teal = color(0x035955)
    static let canvas = adaptive(light: 0xF2F7F6, dark: 0x111D1C)
    static let panel = adaptive(light: 0xFFFFFF, dark: 0x1B2B29)
    static let text = adaptive(light: 0x133C39, dark: 0xEAF7F5)
    static let muted = adaptive(light: 0x49635F, dark: 0xB4CCC8)
    static let border = adaptive(light: 0xBCD0CC, dark: 0x52736D)
    static let warning = adaptive(light: 0x784500, dark: 0xFFD08A)
    static let error = adaptive(light: 0xB02034, dark: 0xFFB1BD)
    static let disabledFill = adaptive(light: 0xDFE9E6, dark: 0x293D39)
    // Dark teal keeps the native white checkmark legible; bright actions use our button style.
    static let controlTint = adaptive(light: 0x035955, dark: 0x82CFCB)

    private static func color(_ hex: UInt32) -> Color {
        Color(nsColor: nsColor(hex))
    }
    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: Double((hex >> 16) & 255) / 255,
                green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255, alpha: 1)
    }
    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            nsColor(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }
}

struct RecipePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? RecipeTheme.teal : RecipeTheme.muted)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(isEnabled ? (configuration.isPressed ? RecipeTheme.aqua : RecipeTheme.turquoise) : RecipeTheme.disabledFill,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isFocused ? RecipeTheme.pink : (isEnabled ? RecipeTheme.teal : RecipeTheme.border),
                                  lineWidth: isFocused || contrast == .increased ? 2 : 1)
            }
    }
}

struct RecipeHeading: View {
    let title: String
    let subtitle: String
    let symbol: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2)
                .foregroundStyle(RecipeTheme.teal)
                .frame(width: 46, height: 46)
                .background(RecipeTheme.aqua, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2.weight(.bold)).foregroundStyle(RecipeTheme.text)
                Text(subtitle).font(.callout).foregroundStyle(RecipeTheme.muted)
            }
        }
    }
}

extension View {
    func recipeSurface() -> some View {
        foregroundStyle(RecipeTheme.text).tint(RecipeTheme.controlTint)
            .background(RecipeTheme.canvas)
    }

    func recipePanel() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RecipeTheme.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(RecipeTheme.border, lineWidth: 1) }
    }
}

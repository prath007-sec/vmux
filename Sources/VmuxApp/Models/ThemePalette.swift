import Foundation

/// Every colour a theme decides, as hex strings so the choices can be checked in tests.
struct ThemePalette: Equatable, Sendable {
    let isDark: Bool
    /// Behind the terminal.
    let canvas: String
    let sidebar: String
    let titlebar: String
    let tabBar: String
    let tabActive: String
    let tabHover: String
    /// Floating panels: the palette, popovers, sheets.
    let panel: String
    let pill: String
    /// Terminal text.
    let foreground: String
    let accent: String
    let green: String
    let amber: String
    let red: String
    let link: String
    /// The 16 ANSI colours.
    let ansi: [UInt32]

    /// The colour text and hairlines are drawn in, at varying opacity.
    var ink: String { isDark ? "#FFFFFF" : "#000000" }
    var primaryTextOpacity: Double { isDark ? 0.90 : 0.88 }
    var secondaryTextOpacity: Double { isDark ? 0.58 : 0.64 }
    var mutedTextOpacity: Double { isDark ? 0.40 : 0.50 }

    static let darkANSI: [UInt32] = [
        0x1D1F21, 0xCC6666, 0xB5BD68, 0xF0C674, 0x81A2BE, 0xB294BB, 0x8ABEB7, 0xC5C8C6,
        0x666666, 0xD54E53, 0xB9CA4A, 0xE7C547, 0x7AA6DA, 0xC397D8, 0x70C0B1, 0xEAEAEA
    ]
    /// Darker hues that stay readable on a white canvas.
    static let lightANSI: [UInt32] = [
        0x24292F, 0xCF222E, 0x116329, 0x7D4E00, 0x0550AE, 0x8250DF, 0x1B7C83, 0x6E7781,
        0x57606A, 0xA40E26, 0x1A7F37, 0x633C01, 0x0969DA, 0x6639BA, 0x3192AA, 0x8C959F
    ]

    static func make(_ preset: VmuxThemePreset, terminalBackground: String? = nil, terminalForeground: String? = nil) -> ThemePalette {
        if preset.isLight {
            let base = preset.canvasHex
            return ThemePalette(
                isDark: false,
                canvas: base,
                sidebar: shifted(base, by: -12), titlebar: shifted(base, by: -8), tabBar: shifted(base, by: -14),
                tabActive: base, tabHover: shifted(base, by: -22), panel: base, pill: shifted(base, by: -26),
                foreground: "#1F2328", accent: "#0969DA",
                green: "#1A7F37", amber: "#9A6700", red: "#CF222E", link: "#0969DA",
                ansi: lightANSI
            )
        }
        // The chrome is a few steps lighter than the canvas. For Matte Dark the canvas itself
        // follows the user's Ghostty background, while the chrome keeps its own neutral grey.
        let base = preset.canvasHex
        if preset == .charcoal {
            // One grey throughout: sidebar, bars and terminal share it, and hairlines and the
            // line on the front tab do the separating.
            return ThemePalette(
                isDark: true,
                canvas: base, sidebar: base, titlebar: base, tabBar: base,
                tabActive: base, tabHover: shifted(base, by: 8), panel: shifted(base, by: 8),
                pill: shifted(base, by: 20),
                foreground: terminalForeground ?? "#E6E6E6", accent: "#3B8EF7",
                green: "#32D74B", amber: "#FFD60A", red: "#FF453A", link: "#58A6FF",
                ansi: darkANSI
            )
        }
        return ThemePalette(
            isDark: true,
            canvas: preset == .matteDark ? (terminalBackground ?? base) : base,
            sidebar: shifted(base, by: 7), titlebar: shifted(base, by: 3), tabBar: shifted(base, by: 4),
            tabActive: shifted(base, by: 14), tabHover: shifted(base, by: 10), panel: shifted(base, by: 10),
            pill: shifted(base, by: 22),
            foreground: terminalForeground ?? "#E6E6E6", accent: "#0085FF",
            green: "#32D74B", amber: "#FFD60A", red: "#FF453A", link: "#58A6FF",
            ansi: darkANSI
        )
    }

    // MARK: - Colour arithmetic

    static func components(_ hex: String) -> (r: Int, g: Int, b: Int)? {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        return (Int((value >> 16) & 0xFF), Int((value >> 8) & 0xFF), Int(value & 0xFF))
    }

    static func hex(_ r: Int, _ g: Int, _ b: Int) -> String {
        func clamp(_ v: Int) -> Int { min(max(v, 0), 255) }
        return String(format: "#%02X%02X%02X", clamp(r), clamp(g), clamp(b))
    }

    /// `hex` with each channel moved by `delta` (out of 255), clamped.
    static func shifted(_ hex: String, by delta: Int) -> String {
        guard let c = components(hex) else { return hex }
        return self.hex(c.r + delta, c.g + delta, c.b + delta)
    }

    /// `ink` painted over `background` at `alpha`.
    static func blended(_ ink: String, over background: String, alpha: Double) -> String {
        guard let i = components(ink), let b = components(background) else { return background }
        func mix(_ x: Int, _ y: Int) -> Int { Int((Double(x) * alpha + Double(y) * (1 - alpha)).rounded()) }
        return hex(mix(i.r, b.r), mix(i.g, b.g), mix(i.b, b.b))
    }

    static func luminance(_ hex: String) -> Double {
        guard let c = components(hex) else { return 0 }
        func channel(_ v: Int) -> Double {
            let s = Double(v) / 255
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    /// WCAG contrast ratio between two colours, from 1 to 21.
    static func contrast(_ a: String, _ b: String) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

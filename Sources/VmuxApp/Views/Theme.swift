import AppKit
import SwiftUI

struct GhosttyUserConfig {
    var fontFamily: String?
    var fontSize: CGFloat = 13
    var backgroundHex: String = "#141414"
    var foregroundHex: String = "#E6E6E6"

    static func load() -> GhosttyUserConfig {
        var cfg = GhosttyUserConfig()
        let paths = [
            NSHomeDirectory() + "/.config/ghostty/config",
            NSHomeDirectory() + "/Library/Application Support/com.mitchellh.ghostty/config"
        ]
        guard let path = paths.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return cfg
        }
        for rawLine in content.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let val = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch key {
            case "font-family":
                if !val.isEmpty { cfg.fontFamily = val }
            case "font-size":
                if let size = Double(val), size >= 8 && size <= 36 {
                    cfg.fontSize = CGFloat(size)
                }
            case "background":
                if val.count == 6 || (val.hasPrefix("#") && val.count == 7) {
                    cfg.backgroundHex = val.hasPrefix("#") ? val : "#\(val)"
                }
            case "foreground":
                if val.count == 6 || (val.hasPrefix("#") && val.count == 7) {
                    cfg.foregroundHex = val.hasPrefix("#") ? val : "#\(val)"
                }
            default:
                break
            }
        }
        return cfg
    }
}

/// Holds the theme in force. It is observable, so any view that reads a `VmuxTheme` colour
/// is redrawn when the theme changes, without having to be rebuilt.
@Observable
final class ThemeState: @unchecked Sendable {
    var palette = ThemePalette.make(.matteDark)
}

enum VmuxTheme {
    static let state = ThemeState()

    /// The theme in force; set by `AppStore.applyTheme`.
    static var palette: ThemePalette {
        get { state.palette }
        set { state.palette = newValue }
    }

    /// White on dark themes, black on light ones: what text and hairlines are tinted from.
    static var ink: Color { palette.isDark ? .white : .black }

    static var sidebarBg: Color { Color(hex: palette.sidebar) }
    static var titlebarBg: Color { Color(hex: palette.titlebar) }
    static var tabBarBg: Color { Color(hex: palette.tabBar) }
    static var tabActiveBg: Color { Color(hex: palette.tabActive) }
    static var tabHoverBg: Color { Color(hex: palette.tabHover) }
    static var canvasBg: Color { Color(hex: palette.canvas) }
    static var panelBg: Color { Color(hex: palette.panel) }
    /// The warm orange agents are marked with on tabs.
    static var agentMark: Color { Color(red: 0.85, green: 0.47, blue: 0.34) }
    static var rowHoverBg: Color { ink.opacity(palette.isDark ? 0.055 : 0.06) }
    static var activeWorkspaceBlue: Color { Color(hex: palette.accent) }
    static var attentionRing: Color { Color(hex: palette.isDark ? "#0A84FF" : palette.accent) }
    static var divider: Color { ink.opacity(palette.isDark ? 0.09 : 0.12) }
    static var subtleBorder: Color { ink.opacity(palette.isDark ? 0.07 : 0.10) }
    static var footerPillBg: Color { Color(hex: palette.pill) }
    static var footerPillBorder: Color { ink.opacity(0.10) }

    static var textPrimary: Color { ink.opacity(palette.primaryTextOpacity) }
    static var textSecondary: Color { ink.opacity(palette.secondaryTextOpacity) }
    static var textMuted: Color { ink.opacity(palette.mutedTextOpacity) }
    static var iconPrimary: Color { ink.opacity(0.72) }
    static var iconSecondary: Color { ink.opacity(palette.isDark ? 0.52 : 0.58) }

    static var green: Color { Color(hex: palette.green) }
    static var amber: Color { Color(hex: palette.amber) }
    static var red: Color { Color(hex: palette.red) }
    static var link: Color { Color(hex: palette.link) }

    static let titlebarHeight: CGFloat = 38
    static let tabBarHeight: CGFloat = 29
    static let defaultSidebarWidth: CGFloat = 244
    static let minSidebarWidth: CGFloat = 180
    static let maxSidebarWidth: CGFloat = 420
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.08; g = 0.08; b = 0.08
        }
        self.init(red: r, green: g, blue: b)
    }
}

extension NSColor {
    static func fromHex(_ hex: String) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        if cleaned.count == 6 {
            return NSColor(
                srgbRed: CGFloat((int >> 16) & 0xFF) / 255.0,
                green: CGFloat((int >> 8) & 0xFF) / 255.0,
                blue: CGFloat(int & 0xFF) / 255.0,
                alpha: 1.0
            )
        }
        return NSColor(srgbRed: 0.078, green: 0.078, blue: 0.078, alpha: 1.0)
    }
}

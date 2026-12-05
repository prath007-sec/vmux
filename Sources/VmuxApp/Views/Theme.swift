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

enum VmuxTheme {
    // Exact neutral matte dark palette matching cmux screenshot
    static let sidebarBg = Color(hex: "#1B1B1B")
    static let titlebarBg = Color(hex: "#171717")
    static let tabBarBg = Color(hex: "#181818")
    static let tabActiveBg = Color(hex: "#222222")
    static let tabHoverBg = Color(hex: "#1E1E1E")
    static let canvasBg = Color(hex: "#141414")
    static let rowHoverBg = Color.white.opacity(0.055)
    static let activeWorkspaceBlue = Color(red: 0.0, green: 0.520, blue: 1.0) // #0085FF
    static let attentionRing = Color(red: 0.039, green: 0.518, blue: 1.0)     // #0A84FF
    static let divider = Color.white.opacity(0.09)
    static let subtleBorder = Color.white.opacity(0.07)
    static let footerPillBg = Color(hex: "#2A2A2C")
    static let footerPillBorder = Color.white.opacity(0.10)

    static let textPrimary = Color.white.opacity(0.90)
    static let textSecondary = Color.white.opacity(0.58)
    static let textMuted = Color.white.opacity(0.40)
    static let iconPrimary = Color.white.opacity(0.72)
    static let iconSecondary = Color.white.opacity(0.52)

    static let green = Color(hex: "#32D74B")
    static let amber = Color(hex: "#FFD60A")
    static let red = Color(hex: "#FF453A")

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

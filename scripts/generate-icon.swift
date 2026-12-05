import AppKit
import CoreGraphics
import Foundation

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()

    guard let ctx = NSGraphicsContext.current?.cgContext else {
        img.unlockFocus()
        return img
    }

    // macOS Big Sur+ squircle inset (~80% of canvas)
    let inset = s * 0.098
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor(srgbRed: 0.09, green: 0.095, blue: 0.11, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for gradient + inner details
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    // Matte dark gradient (#22242A top -> #111216 bottom)
    let colors = [
        NSColor(srgbRed: 0.145, green: 0.152, blue: 0.175, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.075, green: 0.078, blue: 0.092, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle left sidebar strip inside the icon (signature vmux/cmux motif!)
    let sidebarW = rect.width * 0.24
    let sidebarRect = CGRect(x: rect.minX, y: rect.minY, width: sidebarW, height: rect.height)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.035).cgColor)
    ctx.fill(sidebarRect)

    // Vertical divider
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.fill(CGRect(x: rect.minX + sidebarW, y: rect.minY, width: max(1, s * 0.008), height: rect.height))

    // Active blue workspace pill in the sidebar
    let pillX = rect.minX + sidebarW * 0.16
    let pillW = sidebarW * 0.68
    let pillH = rect.height * 0.13
    let pillY = rect.maxY - rect.height * 0.30
    let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.28, cornerHeight: pillH * 0.28, transform: nil)
    ctx.addPath(pillPath)
    ctx.setFillColor(NSColor(srgbRed: 0.0, green: 0.52, blue: 1.0, alpha: 1.0).cgColor)
    ctx.fillPath()

    // Second muted workspace pill
    let pill2Rect = CGRect(x: pillX, y: pillY - pillH * 1.35, width: pillW, height: pillH * 0.85)
    let pill2Path = CGPath(roundedRect: pill2Rect, cornerWidth: pillH * 0.25, cornerHeight: pillH * 0.25, transform: nil)
    ctx.addPath(pill2Path)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.fillPath()

    // Crisp "v_" monogram in the main terminal area
    let mainMinX = rect.minX + sidebarW
    let mainW = rect.width - sidebarW
    let centerX = mainMinX + mainW * 0.50
    let centerY = rect.midY

    let fontSize = rect.width * 0.42
    let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
    let vStr = NSAttributedString(
        string: "v",
        attributes: [
            .font: font,
            .foregroundColor: NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0)
        ]
    )
    let vSize = vStr.size()
    vStr.draw(at: NSPoint(x: centerX - vSize.width * 0.72, y: centerY - vSize.height * 0.52))

    // Electric blue terminal cursor bar "_" next to "v"
    let barW = rect.width * 0.16
    let barH = rect.height * 0.055
    let barX = centerX + vSize.width * 0.16
    let barY = centerY - vSize.height * 0.26
    let barRect = CGRect(x: barX, y: barY, width: barW, height: barH)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barH * 0.35, cornerHeight: barH * 0.35, transform: nil)
    ctx.addPath(barPath)
    ctx.setFillColor(NSColor(srgbRed: 0.0, green: 0.533, blue: 1.0, alpha: 1.0).cgColor)
    ctx.fillPath()

    ctx.restoreGState()

    // Crisp outer rim highlight
    ctx.addPath(path)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()

    img.unlockFocus()
    return img
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: outDir)
try fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    let img = renderIcon(size: px)
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to render \(name)")
    }
    try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
print("Generated iconset at \(outDir)")

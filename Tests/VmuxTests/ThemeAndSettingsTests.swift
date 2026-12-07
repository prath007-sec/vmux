import Testing
import Foundation
import VmuxProtocol
@testable import VmuxApp

@Suite struct ThemePaletteTests {
    @Test func matteDarkKeepsItsOriginalChrome() {
        let p = ThemePalette.make(.matteDark)
        #expect(p.isDark)
        #expect([p.canvas, p.sidebar, p.titlebar, p.tabBar, p.tabActive, p.tabHover]
            == ["#141414", "#1B1B1B", "#171717", "#181818", "#222222", "#1E1E1E"])
        #expect(p.accent == "#0085FF")
    }

    @Test func matteDarkCanvasFollowsTheTerminalBackgroundOthersDoNot() {
        #expect(ThemePalette.make(.matteDark, terminalBackground: "#101820").canvas == "#101820")
        #expect(ThemePalette.make(.matteDark, terminalBackground: "#101820").sidebar == "#1B1B1B")
        #expect(ThemePalette.make(.tokyoNight, terminalBackground: "#101820").canvas == "#1A1B26")
        #expect(ThemePalette.make(.daylight, terminalBackground: "#101820", terminalForeground: "#EEEEEE").foreground == "#1F2328")
    }

    @Test func everyThemeKeepsTextReadable() {
        for preset in VmuxThemePreset.allCases {
            let p = ThemePalette.make(preset)
            #expect(p.isDark != preset.isLight)
            for surface in [p.canvas, p.sidebar, p.titlebar, p.tabBar, p.tabActive, p.panel] {
                let primary = ThemePalette.blended(p.ink, over: surface, alpha: p.primaryTextOpacity)
                let secondary = ThemePalette.blended(p.ink, over: surface, alpha: p.secondaryTextOpacity)
                let muted = ThemePalette.blended(p.ink, over: surface, alpha: p.mutedTextOpacity)
                #expect(ThemePalette.contrast(primary, surface) >= 7, "\(preset.rawValue) primary on \(surface)")
                #expect(ThemePalette.contrast(secondary, surface) >= 4.5, "\(preset.rawValue) secondary on \(surface)")
                #expect(ThemePalette.contrast(muted, surface) >= 3, "\(preset.rawValue) muted on \(surface)")
            }
            // Terminal text and the status colours against the canvas they sit on.
            #expect(ThemePalette.contrast(p.foreground, p.canvas) >= 7, "\(preset.rawValue) terminal text")
            for status in [p.green, p.amber, p.red, p.link] {
                #expect(ThemePalette.contrast(status, p.sidebar) >= 3, "\(preset.rawValue) \(status)")
            }
            // Every ANSI colour except the one closest to the canvas must show up on it.
            let readable = p.ansi.filter { ThemePalette.contrast(String(format: "#%06X", $0), p.canvas) >= 3 }
            #expect(readable.count >= 14, "\(preset.rawValue) ANSI: \(readable.count) of 16 readable")
            #expect(p.ansi.count == 16)
        }
    }

    @Test func colourArithmetic() {
        #expect(ThemePalette.shifted("#141414", by: 7) == "#1B1B1B")
        #expect(ThemePalette.shifted("#FFFFFF", by: 9) == "#FFFFFF")
        #expect(ThemePalette.shifted("#000000", by: -9) == "#000000")
        #expect(ThemePalette.shifted("nonsense", by: 3) == "nonsense")
        #expect(ThemePalette.blended("#FFFFFF", over: "#000000", alpha: 0.5) == "#808080")
        #expect(abs(ThemePalette.contrast("#FFFFFF", "#000000") - 21) < 0.01)
        #expect(abs(ThemePalette.contrast("#777777", "#777777") - 1) < 0.01)
    }

    @Test func presetsAreFoundByNameIncludingTheOldOne() {
        #expect(VmuxThemePreset.named("cmux Matte Dark") == .matteDark)
        #expect(VmuxThemePreset.named("matte dark") == .matteDark)
        #expect(VmuxThemePreset.named(" Daylight ") == .daylight)
        #expect(VmuxThemePreset.named("Neon") == nil)
    }
}

@Suite struct SettingsFileTests {
    func object(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func savingKeepsWhatItDoesNotOwn() throws {
        let existing = Data(#"{"commands":[{"name":"Dev","command":"npm run dev"}],"myOwnKey":7,"themePreset":"Tokyo Night","notificationCommand":"say hi"}"#.utf8)
        let merged = try object(VmuxConfigService.merged(existing: existing, settings: [
            "themePreset": "Daylight", "notificationCommand": nil, "notifyMinSeconds": 30
        ]))
        #expect(merged["themePreset"] as? String == "Daylight")
        #expect(merged["notifyMinSeconds"] as? Int == 30)
        #expect(merged["notificationCommand"] == nil)
        #expect(merged["myOwnKey"] as? Int == 7)
        #expect((merged["commands"] as? [[String: Any]])?.first?["name"] as? String == "Dev")
    }

    @Test func savingWithNoFileStartsOne() throws {
        let merged = try object(VmuxConfigService.merged(existing: nil, settings: ["agentCommand": "claude"]))
        #expect(merged.count == 1 && merged["agentCommand"] as? String == "claude")
    }

    @Test func aRoundTripThroughTheFileLoadsBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/vmux.json")
        #expect(VmuxConfigService.saveGlobalSettings(["themePreset": "Paper", "fontSizeOffset": 2.0, "shortcuts": ["new-window": "cmd+shift+y"]], to: url))
        let loaded = try JSONDecoder().decode(VmuxUserConfigFile.self, from: Data(contentsOf: url))
        #expect(loaded.themePreset == "Paper")
        #expect(loaded.fontSizeOffset == 2)
        #expect(loaded.shortcuts == ["new-window": "cmd+shift+y"])
    }

    @Test func theProjectFileIsFoundFromASubfolderButNotPastHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-home-\(UUID().uuidString)").standardizedFileURL
        let project = home.appendingPathComponent("code/app")
        let deep = project.appendingPathComponent("src/ui")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try #"{"setup":"npm ci","run":"npm run dev","usePort":true}"#.write(to: project.appendingPathComponent("vmux.json"), atomically: true, encoding: .utf8)
        // A file in the home folder itself is somebody's settings, not a project.
        try #"{"setup":"rm -rf /"}"#.write(to: home.appendingPathComponent("vmux.json"), atomically: true, encoding: .utf8)

        let found = VmuxConfigService.loadProjectConfig(in: deep.path, home: home.path)
        #expect(found?.setup == "npm ci" && found?.run == "npm run dev" && found?.usePort == true)
        #expect(VmuxConfigService.loadProjectConfig(in: home.appendingPathComponent("code").path, home: home.path) == nil)
        #expect(VmuxConfigService.loadProjectConfig(in: home.path, home: home.path) == nil)
    }

    @Test func aBrokenFileIsLeftAlone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vmux.json")
        let broken = #"{"themePreset": "Tokyo Night",   // my note"#
        try broken.write(to: url, atomically: true, encoding: .utf8)
        #expect(!VmuxConfigService.saveGlobalSettings(["themePreset": "Daylight"], to: url))
        #expect(try String(contentsOf: url, encoding: .utf8) == broken)
    }
}

@Suite struct WorkspacePortsTests {
    @Test func eachWorkspaceGetsItsOwnBlock() {
        #expect(WorkspacePorts.base(forWorkspace: 1) == 4000)
        #expect(WorkspacePorts.base(forWorkspace: 2) == 4010)
        #expect(WorkspacePorts.base(forWorkspace: 0) == 4000)
        let bases = (1...WorkspacePorts.blocks).map(WorkspacePorts.base(forWorkspace:))
        #expect(Set(bases).count == bases.count)
        #expect(bases.max()! + WorkspacePorts.blockSize - 1 < 60000)
        #expect(WorkspacePorts.base(forWorkspace: WorkspacePorts.blocks + 1) == 4000)
    }

    @Test func portIsOnlySetWhenTheProjectAsks() {
        #expect(WorkspacePorts.environment(forWorkspace: 3, setPORT: false) == ["VMUX_PORT": "4020", "VMUX_PORT_END": "4029"])
        #expect(WorkspacePorts.environment(forWorkspace: 3, setPORT: true)["PORT"] == "4020")
    }

    @Test func setupThenRun() {
        #expect(WorkspacePorts.setupLine(setup: " npm ci ", run: "npm run dev") == "npm ci && npm run dev")
        #expect(WorkspacePorts.setupLine(setup: nil, run: "make serve") == "make serve")
        #expect(WorkspacePorts.setupLine(setup: "  ", run: nil) == nil)
    }

    @Test func onlyServerPortsGetAButtonInTheSidebar() {
        #expect(WorkspacePorts.worthShowing([65187, 3000, 49191, 8080, 49152, 49151, 0]) == [3000, 8080, 49151])
    }
}

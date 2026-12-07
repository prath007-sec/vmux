import Foundation

/// Where the app keeps its files.
///
/// Setting `VMUX_PROFILE_DIR` moves all of them into one directory and stops the app from
/// installing its skill and instructions into the user's agent folders. That gives a
/// development or test copy a life of its own next to an installed one.
enum VmuxPaths {
    static var profileDirectory: URL? {
        guard let raw = ProcessInfo.processInfo.environment["VMUX_PROFILE_DIR"], !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var isIsolatedProfile: Bool { profileDirectory != nil }

    private static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Vmux", isDirectory: true)
    }

    static var stateFile: URL {
        (profileDirectory ?? applicationSupport).appendingPathComponent("state.json")
    }

    static var globalConfigFile: URL {
        if let profileDirectory { return profileDirectory.appendingPathComponent("vmux.json") }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/vmux/vmux.json")
    }

    static var scrollbackDirectory: URL {
        (profileDirectory ?? applicationSupport).appendingPathComponent("scrollback", isDirectory: true)
    }

    static var bashIntegrationFile: URL {
        (profileDirectory ?? applicationSupport).appendingPathComponent("shell-integration/bash/vmux.bashrc")
    }

    /// Added to XDG_DATA_DIRS in fish panes; holds `fish/vendor_conf.d/vmux.fish`.
    static var fishIntegrationDataDirectory: URL {
        (profileDirectory ?? applicationSupport).appendingPathComponent("shell-integration/fish-data", isDirectory: true)
    }

    static var zshIntegrationDirectory: URL {
        (profileDirectory ?? applicationSupport).appendingPathComponent("shell-integration/zsh", isDirectory: true)
    }
}

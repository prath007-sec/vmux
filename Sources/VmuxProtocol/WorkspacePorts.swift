import Foundation

/// A block of local ports for each workspace, so servers started in different workspaces
/// (several agents each running a dev server, say) do not collide.
public enum WorkspacePorts {
    public static let first = 4000
    public static let blockSize = 10
    /// Blocks before the numbering wraps round; keeps every port below 60000.
    public static let blocks = 5600

    /// The first port of the block for the workspace numbered `number` (1, 2, 3…).
    /// Ports worth a button in the sidebar. Those from 49152 up are handed out by the system
    /// for a program's private use (agents talking to their helpers), not servers to open.
    public static func worthShowing(_ ports: [Int]) -> [Int] {
        ports.filter { $0 > 0 && $0 < 49152 }.sorted()
    }

    public static func base(forWorkspace number: Int) -> Int {
        first + ((max(number, 1) - 1) % blocks) * blockSize
    }

    /// What goes into a pane's environment. `PORT` is set only when the project asks for
    /// it, because many programs read it and would move without being told to.
    public static func environment(forWorkspace number: Int, setPORT: Bool) -> [String: String] {
        let base = base(forWorkspace: number)
        var env = ["VMUX_PORT": "\(base)", "VMUX_PORT_END": "\(base + blockSize - 1)"]
        if setPORT { env["PORT"] = "\(base)" }
        return env
    }

    /// One shell line that runs a project's setup and then its long-running command.
    public static func setupLine(setup: String?, run: String?) -> String? {
        let parts = [setup, run].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " && ")
    }
}

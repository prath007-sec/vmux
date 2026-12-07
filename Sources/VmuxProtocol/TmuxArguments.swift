import Foundation

/// Parses the arguments that follow a tmux subcommand, for the tmux compatibility shim.
public struct TmuxArguments: Equatable, Sendable {
    public var options: [String: String] = [:]
    public var flags: Set<String> = []
    public var positionals: [String] = []

    public init() {}

    /// Flags that take a value for every subcommand the shim handles.
    static let valueFlags: Set<String> = ["-t", "-c", "-F", "-n", "-s", "-T", "-x", "-y"]

    /// `-l` is a size for split-window and resize-pane, but for send-keys it is a plain
    /// flag meaning "the following words are literal text".
    static func takesValue(_ flag: String, subcommand: String) -> Bool {
        if flag == "-l" {
            return !isSendKeys(subcommand)
        }
        return valueFlags.contains(flag)
    }

    public static func isSendKeys(_ subcommand: String) -> Bool {
        subcommand == "send-keys" || subcommand == "send"
    }

    public static func parse(_ argv: [String], subcommand: String) -> TmuxArguments {
        var result = TmuxArguments()
        var i = 0
        while i < argv.count {
            let a = argv[i]
            if a == "--" {
                if i + 1 < argv.count {
                    result.positionals.append(contentsOf: argv[(i + 1)...])
                }
                break
            }
            if a.hasPrefix("-") && a.count >= 2 && !a.hasPrefix("--") {
                if takesValue(a, subcommand: subcommand), i + 1 < argv.count {
                    result.options[a] = argv[i + 1]
                    i += 2
                    continue
                } else if a.count > 2 {
                    for ch in a.dropFirst() {
                        result.flags.insert("-\(ch)")
                    }
                } else {
                    result.flags.insert(a)
                }
            } else {
                result.positionals.append(a)
            }
            i += 1
        }
        return result
    }
}

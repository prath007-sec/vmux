import Foundation

public enum VmuxDefaults {
    public static let socketEnvVar = "VMUX_SOCKET_PATH"
    public static let workspaceEnvVar = "VMUX_WORKSPACE_ID"
    public static let paneEnvVar = "VMUX_PANE_ID"
    public static let surfaceEnvVar = "VMUX_SURFACE_ID"
    public static let surfaceNumEnvVar = "VMUX_SURFACE_NUM"

    /// Where builds before the socket moved out of /tmp listened.
    public static let legacySocketPath = "/tmp/vmux.sock"

    /// Default location: a per-user state directory, so other local users cannot reach it.
    public static var defaultSocketPath: String {
        NSHomeDirectory() + "/.local/state/vmux/vmux.sock"
    }

    /// The path the app listens on, and the one exported to panes.
    public static var socketPath: String {
        if let env = ProcessInfo.processInfo.environment[socketEnvVar], !env.isEmpty {
            return env
        }
        return defaultSocketPath
    }

    /// The path a client should connect to. Outside a pane (no environment variable) it
    /// falls back to the legacy location when only an older app is running, provided that
    /// socket belongs to the current user.
    public static var clientSocketPath: String {
        if let env = ProcessInfo.processInfo.environment[socketEnvVar], !env.isEmpty {
            return env
        }
        return resolveClientSocketPath(defaultPath: defaultSocketPath, legacyPath: legacySocketPath)
    }

    static func resolveClientSocketPath(defaultPath: String, legacyPath: String) -> String {
        var st = stat()
        if lstat(defaultPath, &st) == 0 {
            return defaultPath
        }
        if lstat(legacyPath, &st) == 0,
           (st.st_mode & S_IFMT) == S_IFSOCK,
           st.st_uid == geteuid() {
            return legacyPath
        }
        return defaultPath
    }
}

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSONValue")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var intValue: Int? {
        if case .int(let i) = self { return i }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
}

public struct VmuxRequest: Codable, Sendable {
    public let id: String
    public let command: String
    public let params: [String: String]

    public init(id: String = UUID().uuidString, command: String, params: [String: String] = [:]) {
        self.id = id
        self.command = command
        self.params = params
    }
}

public struct VmuxResponse: Codable, Sendable {
    public let id: String
    public let ok: Bool
    public let error: String?
    public let data: JSONValue?

    public init(id: String, ok: Bool, error: String? = nil, data: JSONValue? = nil) {
        self.id = id
        self.ok = ok
        self.error = error
        self.data = data
    }

    public static func success(id: String, data: JSONValue? = nil) -> VmuxResponse {
        VmuxResponse(id: id, ok: true, error: nil, data: data)
    }

    public static func failure(id: String, error: String) -> VmuxResponse {
        VmuxResponse(id: id, ok: false, error: error, data: nil)
    }
}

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
    /// True when the request used the second wire format (`method`, typed params), which is
    /// answered with `result` and a structured `error`.
    public let isV2: Bool

    public init(id: String = UUID().uuidString, command: String, params: [String: String] = [:]) {
        self.id = id
        self.command = command
        self.params = params
        self.isV2 = false
    }

    private enum CodingKeys: String, CodingKey { case id, command, method, params }

    /// Accepts both wire formats:
    /// - v1: `{"id": "...", "command": "send", "params": {"text": "hi"}}`
    /// - v2: `{"id": 7, "method": "send", "params": {"text": "hi", "newline": false}}`
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) {
            id = s
        } else if let n = try? c.decode(Int.self, forKey: .id) {
            id = String(n)
        } else {
            id = UUID().uuidString
        }
        if let method = try c.decodeIfPresent(String.self, forKey: .method) {
            // Either `workspace.list` or `list_workspaces` style is taken as the command name.
            command = method
            isV2 = true
        } else {
            command = try c.decode(String.self, forKey: .command)
            isV2 = false
        }
        let raw = try c.decodeIfPresent([String: JSONValue].self, forKey: .params) ?? [:]
        var flat: [String: String] = [:]
        for (key, value) in raw {
            switch value {
            case .string(let s): flat[key] = s
            case .int(let i): flat[key] = String(i)
            case .double(let d): flat[key] = String(d)
            case .bool(let b): flat[key] = b ? "true" : "false"
            case .null: break
            case .array, .object:
                if let data = try? JSONEncoder().encode(value) { flat[key] = String(decoding: data, as: UTF8.self) }
            }
        }
        params = flat
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(command, forKey: .command)
        try c.encode(params, forKey: .params)
    }
}

public struct VmuxResponse: Codable, Sendable {
    public let id: String
    public let ok: Bool
    public let error: String?
    public let data: JSONValue?
    /// A short machine-readable reason for a failure, such as `unknown_method`.
    public let code: String?

    public init(id: String, ok: Bool, error: String? = nil, data: JSONValue? = nil, code: String? = nil) {
        self.id = id
        self.ok = ok
        self.error = error
        self.data = data
        self.code = code
    }

    public static func success(id: String, data: JSONValue? = nil) -> VmuxResponse {
        VmuxResponse(id: id, ok: true, error: nil, data: data)
    }

    public static func failure(id: String, error: String, code: String? = nil) -> VmuxResponse {
        VmuxResponse(id: id, ok: false, error: error, data: nil, code: code)
    }

    /// The second wire format: `{"id", "ok", "result"}` or `{"id", "ok", "error": {"code", "message"}}`.
    public func encodedV2() -> Data {
        var obj: [String: JSONValue] = ["id": .string(id), "ok": .bool(ok)]
        if ok {
            obj["result"] = data ?? .object([:])
        } else {
            obj["error"] = .object([
                "code": .string(code ?? VmuxResponse.inferCode(from: error ?? "")),
                "message": .string(error ?? "Request failed")
            ])
        }
        return (try? JSONEncoder().encode(JSONValue.object(obj))) ?? Data("{}".utf8)
    }

    static func inferCode(from message: String) -> String {
        let m = message.lowercased()
        if m.hasPrefix("unknown command") { return "unknown_method" }
        if m.contains("not found") || m.hasPrefix("unknown ") { return "not_found" }
        if m.contains("missing") || m.contains("malformed") || m.contains("invalid") { return "invalid_params" }
        if m.contains("not allowed") { return "forbidden" }
        return "failed"
    }
}

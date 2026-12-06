import Foundation
import SQLite3

struct WorkspaceTokenSnapshot: Equatable, Sendable {
    let totalTokens: Int
    let inputTokens: Int
    let cachedTokens: Int
    let outputTokens: Int
    let latestPromptTokens: Int
    let contextWindow: Int
    let contextPercent: Double
    let latestModel: String?
    let provider: String
    let lastUpdated: Date
}

struct AgentTokenSummary: Equatable, Sendable {
    let todayInputTokens: Int
    let todayCachedTokens: Int
    let todayOutputTokens: Int
    let todayTotalTokens: Int
    let byProvider: [String: Int]
    let byWorkspacePath: [String: WorkspaceTokenSnapshot]
    let latestActiveModel: String?
    let latestActiveContextPercent: Double?

    static let empty = AgentTokenSummary(
        todayInputTokens: 0,
        todayCachedTokens: 0,
        todayOutputTokens: 0,
        todayTotalTokens: 0,
        byProvider: [:],
        byWorkspacePath: [:],
        latestActiveModel: nil,
        latestActiveContextPercent: nil
    )
}

private struct TurnTokenRecord: Sendable {
    let timestamp: Date
    let provider: String
    let cwd: String?
    let model: String?
    let inputTokens: Int
    let cachedTokens: Int
    let outputTokens: Int
    let contextWindow: Int

    var totalTokens: Int {
        inputTokens + cachedTokens + outputTokens
    }

    var promptTokens: Int {
        inputTokens + cachedTokens
    }
}

private struct CachedLogFile {
    let mtime: Date
    let fileSize: UInt64
    let records: [TurnTokenRecord]
}

actor AgentTokenTracker {
    static let shared = AgentTokenTracker()

    private var fileCache: [String: CachedLogFile] = [:]
    private var cachedWorkspaceMap: (dbMtime: Date, dbSize: UInt64, walMtime: Date?, walSize: UInt64, mapping: [String: String])? = nil

    private let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private let isoStandardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    func collectTodaySummary(after resetCutoff: Date?) -> AgentTokenSummary {
        let now = Date()
        let lookbackCutoff = now.addingTimeInterval(-172_800) // 48h mtime filter
        let calendar = Calendar.current

        var allRecords: [TurnTokenRecord] = []
        allRecords.append(contentsOf: scanAntigravityCLILogs(lookbackCutoff: lookbackCutoff))
        allRecords.append(contentsOf: scanGeminiCLILogs(lookbackCutoff: lookbackCutoff))
        allRecords.append(contentsOf: scanCodexLogs(lookbackCutoff: lookbackCutoff))
        allRecords.append(contentsOf: scanClaudeLogs(lookbackCutoff: lookbackCutoff))

        let todayRecords = allRecords.filter { rec in
            guard calendar.isDate(rec.timestamp, inSameDayAs: now) else { return false }
            if let resetCutoff, rec.timestamp <= resetCutoff { return false }
            return rec.totalTokens > 0
        }

        guard !todayRecords.isEmpty else {
            return .empty
        }

        var totalInput = 0
        var totalCached = 0
        var totalOutput = 0
        var byProvider: [String: Int] = [:]

        // Aggregate per normalized workspace CWD
        struct WorkspaceAccumulator {
            var input = 0
            var cached = 0
            var output = 0
            var latestPrompt = 0
            var contextWindow = 200_000
            var latestModel: String?
            var provider = "agy"
            var lastUpdated = Date.distantPast
        }

        var wsMap: [String: WorkspaceAccumulator] = [:]
        var overallLatestDate = Date.distantPast
        var overallLatestModel: String?
        var overallLatestCtxPct: Double?

        for rec in todayRecords {
            totalInput += rec.inputTokens
            totalCached += rec.cachedTokens
            totalOutput += rec.outputTokens
            byProvider[rec.provider, default: 0] += rec.totalTokens

            if rec.timestamp >= overallLatestDate {
                overallLatestDate = rec.timestamp
                if let m = rec.model, !m.isEmpty {
                    overallLatestModel = m
                }
                if rec.promptTokens > 0 && rec.contextWindow > 0 {
                    overallLatestCtxPct = min(100.0, (Double(rec.promptTokens) / Double(rec.contextWindow)) * 100.0)
                }
            }

            if let rawCWD = rec.cwd, !rawCWD.isEmpty {
                let normPath = URL(fileURLWithPath: rawCWD).standardizedFileURL.path
                var acc = wsMap[normPath] ?? WorkspaceAccumulator()
                acc.input += rec.inputTokens
                acc.cached += rec.cachedTokens
                acc.output += rec.outputTokens
                if rec.timestamp >= acc.lastUpdated {
                    acc.lastUpdated = rec.timestamp
                    acc.latestPrompt = rec.promptTokens
                    acc.contextWindow = rec.contextWindow
                    acc.provider = rec.provider
                    if let m = rec.model, !m.isEmpty {
                        acc.latestModel = m
                    }
                }
                wsMap[normPath] = acc
            }
        }

        var snapshots: [String: WorkspaceTokenSnapshot] = [:]
        for (path, acc) in wsMap {
            let total = acc.input + acc.cached + acc.output
            let ctxPct = acc.contextWindow > 0
                ? min(100.0, (Double(acc.latestPrompt) / Double(acc.contextWindow)) * 100.0)
                : 0.0
            snapshots[path] = WorkspaceTokenSnapshot(
                totalTokens: total,
                inputTokens: acc.input,
                cachedTokens: acc.cached,
                outputTokens: acc.output,
                latestPromptTokens: acc.latestPrompt,
                contextWindow: acc.contextWindow,
                contextPercent: ctxPct,
                latestModel: acc.latestModel,
                provider: acc.provider,
                lastUpdated: acc.lastUpdated
            )
        }

        return AgentTokenSummary(
            todayInputTokens: totalInput,
            todayCachedTokens: totalCached,
            todayOutputTokens: totalOutput,
            todayTotalTokens: totalInput + totalCached + totalOutput,
            byProvider: byProvider,
            byWorkspacePath: snapshots,
            latestActiveModel: overallLatestModel,
            latestActiveContextPercent: overallLatestCtxPct
        )
    }

    // MARK: - 1. Antigravity CLI (agy)

    private func scanAntigravityCLILogs(lookbackCutoff: Date) -> [TurnTokenRecord] {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/antigravity-cli")
        let brainDir = root.appendingPathComponent("brain")
        guard FileManager.default.fileExists(atPath: brainDir.path) else { return [] }

        let convWorkspaceMap = loadAntigravityWorkspaceMap(dbPath: root.appendingPathComponent("conversation_summaries.db").path)
        guard let convDirs = try? FileManager.default.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [TurnTokenRecord] = []
        for convDir in convDirs {
            let convID = convDir.lastPathComponent
            let logURL = convDir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard let attrs = recentFileAttributes(at: logURL, lookbackCutoff: lookbackCutoff) else { continue }
            let mappedCWD = convWorkspaceMap[convID]
            let records = cachedOrParse(path: logURL.path, mtime: attrs.mtime, size: attrs.size) {
                self.parseAntigravityTranscript(url: logURL, cwd: mappedCWD)
            }
            results.append(contentsOf: records)
        }
        return results
    }

    private func loadAntigravityWorkspaceMap(dbPath: String) -> [String: String] {
        guard FileManager.default.fileExists(atPath: dbPath) else { return [:] }
        let dbURL = URL(fileURLWithPath: dbPath)
        let dbVals = try? dbURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let dbMtime = dbVals?.contentModificationDate ?? .distantPast
        let dbSize = UInt64(dbVals?.fileSize ?? 0)

        let walURL = URL(fileURLWithPath: dbPath + "-wal")
        let walVals = try? walURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let walMtime = walVals?.contentModificationDate
        let walSize = UInt64(walVals?.fileSize ?? 0)

        if let cached = cachedWorkspaceMap,
           cached.dbMtime == dbMtime,
           cached.dbSize == dbSize,
           cached.walMtime == walMtime,
           cached.walSize == walSize {
            return cached.mapping
        }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbPath, &db, flags, nil) == SQLITE_OK, let db else {
            return [:]
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let query = "SELECT conversation_id, workspace_uris FROM conversation_summaries;"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }

        var mapping: [String: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cidPtr = sqlite3_column_text(stmt, 0),
                  let urisPtr = sqlite3_column_text(stmt, 1) else { continue }
            let cid = String(cString: cidPtr)
            let urisRaw = String(cString: urisPtr)
            if let data = urisRaw.data(using: .utf8),
               let uriStrings = try? JSONDecoder().decode([String].self, from: data),
               let firstURI = uriStrings.first,
               let url = URL(string: firstURI) {
                mapping[cid] = url.standardizedFileURL.path
            }
        }
        cachedWorkspaceMap = (dbMtime, dbSize, walMtime, walSize, mapping)
        return mapping
    }

    private func parseAntigravityTranscript(url: URL, cwd: String?) -> [TurnTokenRecord] {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else { return [] }

        var records: [TurnTokenRecord] = []
        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else { continue }
            let input = obj["input_tokens"] as? Int ?? 0
            let cached = obj["cache_read_tokens"] as? Int ?? 0
            let output = obj["output_tokens"] as? Int ?? 0
            guard input + cached + output > 0,
                  let tsStr = obj["created_at"] as? String,
                  let ts = parseTimestamp(tsStr) else { continue }

            let model = obj["model"] as? String
            records.append(TurnTokenRecord(
                timestamp: ts,
                provider: "agy",
                cwd: cwd,
                model: model,
                inputTokens: input,
                cachedTokens: cached,
                outputTokens: output,
                contextWindow: 1_000_000
            ))
        }
        return records
    }

    // MARK: - 2. Gemini CLI (gemini)

    private func scanGeminiCLILogs(lookbackCutoff: Date) -> [TurnTokenRecord] {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/tmp")
        let files = enumerateRecentFiles(under: root, lookbackCutoff: lookbackCutoff) { url in
            let name = url.lastPathComponent
            return name.hasPrefix("session-") && name.hasSuffix(".json")
        }

        var results: [TurnTokenRecord] = []
        for (url, mtime, size) in files {
            let records = cachedOrParse(path: url.path, mtime: mtime, size: size) {
                self.parseGeminiSessionJSON(url: url)
            }
            results.append(contentsOf: records)
        }
        return results
    }

    private func parseGeminiSessionJSON(url: URL) -> [TurnTokenRecord] {
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]] else { return [] }

        let sessionCWD = root["cwd"] as? String
        var records: [TurnTokenRecord] = []

        for msg in messages {
            guard let tokens = msg["tokens"] as? [String: Any],
                  let tsStr = msg["timestamp"] as? String,
                  let ts = parseTimestamp(tsStr) else { continue }
            let input = tokens["input"] as? Int ?? 0
            let cached = tokens["cached"] as? Int ?? 0
            let output = (tokens["output"] as? Int ?? 0) + (tokens["thoughts"] as? Int ?? 0)
            guard input + cached + output > 0 else { continue }
            let model = msg["model"] as? String
            records.append(TurnTokenRecord(
                timestamp: ts,
                provider: "gemini",
                cwd: sessionCWD,
                model: model,
                inputTokens: input,
                cachedTokens: cached,
                outputTokens: output,
                contextWindow: 1_000_000
            ))
        }
        return records
    }

    // MARK: - 3. Codex CLI (codex)

    private func scanCodexLogs(lookbackCutoff: Date) -> [TurnTokenRecord] {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions")
        let files = enumerateRecentFiles(under: root, lookbackCutoff: lookbackCutoff) { url in
            url.pathExtension == "jsonl"
        }

        var results: [TurnTokenRecord] = []
        for (url, mtime, size) in files {
            let records = cachedOrParse(path: url.path, mtime: mtime, size: size) {
                self.parseCodexJSONL(url: url)
            }
            results.append(contentsOf: records)
        }
        return results
    }

    private func parseCodexJSONL(url: URL) -> [TurnTokenRecord] {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else { return [] }

        var sessionCWD: String?
        var sessionModel: String?
        var records: [TurnTokenRecord] = []

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let type = obj["type"] as? String,
                  let payload = obj["payload"] as? [String: Any] else { continue }

            if type == "session_meta" || type == "turn_context" {
                if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                    sessionCWD = cwd
                }
                if let model = payload["model"] as? String, !model.isEmpty {
                    sessionModel = model
                }
            } else if type == "event_msg",
                      (payload["type"] as? String) == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let last = info["last_token_usage"] as? [String: Any],
                      let tsStr = obj["timestamp"] as? String,
                      let ts = parseTimestamp(tsStr) {
                let input = last["input_tokens"] as? Int ?? 0
                let cached = last["cached_input_tokens"] as? Int ?? 0
                let output = last["output_tokens"] as? Int ?? 0
                let ctxWin = info["model_context_window"] as? Int ?? 200_000
                guard input + cached + output > 0 else { continue }

                records.append(TurnTokenRecord(
                    timestamp: ts,
                    provider: "codex",
                    cwd: sessionCWD,
                    model: sessionModel,
                    inputTokens: input,
                    cachedTokens: cached,
                    outputTokens: output,
                    contextWindow: ctxWin
                ))
            }
        }
        return records
    }

    // MARK: - 4. Claude Code (claude)

    private func scanClaudeLogs(lookbackCutoff: Date) -> [TurnTokenRecord] {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects")
        let files = enumerateRecentFiles(under: root, lookbackCutoff: lookbackCutoff) { url in
            url.pathExtension == "jsonl"
        }

        var results: [TurnTokenRecord] = []
        for (url, mtime, size) in files {
            let records = cachedOrParse(path: url.path, mtime: mtime, size: size) {
                self.parseClaudeJSONL(url: url)
            }
            results.append(contentsOf: records)
        }
        return results
    }

    private func parseClaudeJSONL(url: URL) -> [TurnTokenRecord] {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else { return [] }

        var byMessageID: [String: TurnTokenRecord] = [:]
        var orderedKeys: [String] = []

        for (lineIndex, line) in content.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let tsStr = obj["timestamp"] as? String,
                  let ts = parseTimestamp(tsStr) else { continue }

            let model = message["model"] as? String
            if model == "<synthetic>" { continue }

            let input = usage["input_tokens"] as? Int ?? 0
            let cached = (usage["cache_read_input_tokens"] as? Int ?? 0)
                + (usage["cache_creation_input_tokens"] as? Int ?? 0)
            let output = usage["output_tokens"] as? Int ?? 0
            guard input + cached + output > 0 else { continue }

            let cwd = obj["cwd"] as? String
            let msgID = (message["id"] as? String) ?? "line-\(lineIndex)"
            let rec = TurnTokenRecord(
                timestamp: ts,
                provider: "claude",
                cwd: cwd,
                model: model,
                inputTokens: input,
                cachedTokens: cached,
                outputTokens: output,
                contextWindow: 200_000
            )
            if byMessageID[msgID] == nil {
                orderedKeys.append(msgID)
            }
            byMessageID[msgID] = rec
        }

        return orderedKeys.compactMap { byMessageID[$0] }
    }

    // MARK: - Helpers

    private func parseTimestamp(_ raw: String) -> Date? {
        if let d = isoFractionalFormatter.date(from: raw) {
            return d
        }
        return isoStandardFormatter.date(from: raw)
    }

    private func recentFileAttributes(at url: URL, lookbackCutoff: Date) -> (mtime: Date, size: UInt64)? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
              values.isRegularFile == true,
              let mtime = values.contentModificationDate,
              mtime >= lookbackCutoff else {
            return nil
        }
        return (mtime, UInt64(values.fileSize ?? 0))
    }

    private func enumerateRecentFiles(
        under root: URL,
        lookbackCutoff: Date,
        matches: (URL) -> Bool
    ) -> [(url: URL, mtime: Date, size: UInt64)] {
        guard FileManager.default.fileExists(atPath: root.path),
              let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var found: [(URL, Date, UInt64)] = []
        for case let fileURL as URL in enumerator {
            guard matches(fileURL),
                  let attrs = recentFileAttributes(at: fileURL, lookbackCutoff: lookbackCutoff) else {
                continue
            }
            found.append((fileURL, attrs.mtime, attrs.size))
        }
        return found
    }

    private func cachedOrParse(
        path: String,
        mtime: Date,
        size: UInt64,
        parse: () -> [TurnTokenRecord]
    ) -> [TurnTokenRecord] {
        if let cached = fileCache[path], cached.mtime == mtime, cached.fileSize == size {
            return cached.records
        }
        let parsed = parse()
        fileCache[path] = CachedLogFile(mtime: mtime, fileSize: size, records: parsed)
        return parsed
    }
}

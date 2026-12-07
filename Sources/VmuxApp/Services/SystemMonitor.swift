import Foundation
import Darwin

struct PaneTelemetry: Sendable {
    let cwd: String?
    let gitBranch: String?
    let gitDirty: Bool
    let listeningPorts: [Int]
    let prInfo: WorkspacePRInfo?
}

struct TokenTelemetrySample: Sendable {
    let tokens: Int?
    let contextPercent: Double?
    let model: String?
}

actor SystemMonitor {
    static let shared = SystemMonitor()

    private var prevUserTicks: UInt32 = 0
    private var prevSysTicks: UInt32 = 0
    private var prevIdleTicks: UInt32 = 0
    private var prevNiceTicks: UInt32 = 0
    private var hasPrevCPUSample: Bool = false
    private var gitCache: [String: (date: Date, dirty: Bool)] = [:]
    private var prCache: [String: (date: Date, info: WorkspacePRInfo?)] = [:]

    /// One pass over the process table, shared by every pane in a refresh.
    func processTable() -> PortScanner.ProcessTable {
        PortScanner.processTable()
    }

    /// Forces the next `inspect` of `path` to re-check for uncommitted changes.
    func invalidateGit(at path: String) {
        gitCache.removeValue(forKey: path)
    }

    /// - Parameter reportedCWD: the directory the pane's shell last reported while sitting at
    ///   its prompt. When nil the directory is looked up from the deepest child process, which
    ///   is what keeps nested shells and long-running agents accurate.
    func inspect(
        shellPID: pid_t?,
        fallbackCWD: String,
        isAppActive: Bool = true,
        reportedCWD: String? = nil,
        processTable: PortScanner.ProcessTable? = nil
    ) async -> PaneTelemetry {
        let resolvedCWD = reportedCWD
            ?? shellPID.flatMap { Self.currentWorkingDirectory(for: $0) }
            ?? fallbackCWD
        // The branch is read from HEAD on every refresh, so a checkout made by a program
        // that never returns to the prompt still shows up.
        let branch = GitHead.branch(at: resolvedCWD)
        let dirty = branch != nil ? cachedGitDirty(at: resolvedCWD, isAppActive: isAppActive) : false
        let ports = shellPID.map { Self.listeningPorts(forShell: $0, table: processTable ?? PortScanner.processTable()) } ?? []
        let prInfo = (isAppActive && branch != nil)
            ? cachedPRStatus(at: resolvedCWD, branch: branch!)
            : nil
        return PaneTelemetry(
            cwd: resolvedCWD,
            gitBranch: branch,
            gitDirty: dirty,
            listeningPorts: ports,
            prInfo: prInfo
        )
    }

    private func cachedPRStatus(at path: String, branch: String) -> WorkspacePRInfo? {
        guard !branch.isEmpty, branch != "HEAD" else { return nil }
        let key = "\(path)::\(branch)"
        let now = Date()
        if let entry = prCache[key], now.timeIntervalSince(entry.date) < 30.0 {
            return entry.info
        }
        let fresh = Self.fetchPRInfo(at: path)
        prCache[key] = (now, fresh)
        return fresh
    }

    private static func fetchPRInfo(at path: String) -> WorkspacePRInfo? {
        let ghPaths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        guard let ghBin = ghPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ghBin)
        proc.arguments = ["pr", "view", "--json", "number,state,url,statusCheckRollup"]
        proc.currentDirectoryURL = URL(fileURLWithPath: path)
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let number = obj["number"] as? Int else {
            return nil
        }
        let state = (obj["state"] as? String) ?? "OPEN"
        let url = (obj["url"] as? String) ?? ""
        var ci: PRCIStatus = .none
        var failing: [String] = []
        if let checks = obj["statusCheckRollup"] as? [[String: Any]], !checks.isEmpty {
            var sawPending = false
            var sawPassing = false
            var sawFailing = false
            for chk in checks {

                let conclusion = ((chk["conclusion"] as? String) ?? "").uppercased()
                let status = ((chk["status"] as? String) ?? "").uppercased()
                let stateStr = ((chk["state"] as? String) ?? "").uppercased()
                if conclusion == "FAILURE" || conclusion == "TIMED_OUT" || stateStr == "FAILURE" || stateStr == "ERROR" {
                    sawFailing = true
                    if let name = (chk["name"] as? String) ?? (chk["context"] as? String), !failing.contains(name) {
                        failing.append(name)
                    }
                } else if status == "IN_PROGRESS" || status == "QUEUED" || stateStr == "PENDING" {
                    sawPending = true
                } else if conclusion == "SUCCESS" || stateStr == "SUCCESS" {
                    sawPassing = true
                }
            }
            if sawFailing { ci = .failing }
            else if sawPending { ci = .pending }
            else if sawPassing { ci = .passing }
        }
        return WorkspacePRInfo(number: number, state: state, url: url, ciStatus: ci, failingChecks: failing)
    }

    private func cachedGitDirty(at path: String, isAppActive: Bool) -> Bool {
        let ttl: TimeInterval = isAppActive ? 4.0 : 12.0
        let now = Date()
        if let entry = gitCache[path], now.timeIntervalSince(entry.date) < ttl {
            return entry.dirty
        }
        let dirty = Self.gitDirty(at: path)
        gitCache[path] = (now, dirty)
        return dirty
    }

    func sampleSystemResources() -> SystemResourceSnapshot {
        let cpuPct = sampleCPUPercent()
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / (1024.0 * 1024.0 * 1024.0)
        let usedGB = sampleMemoryUsedGB(fallbackTotalGB: totalGB)
        return SystemResourceSnapshot(
            cpuPercent: cpuPct,
            memoryUsedGB: usedGB,
            memoryTotalGB: totalGB
        )
    }

    private func sampleCPUPercent() -> Int {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var cpuInfo = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &cpuInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let user = cpuInfo.cpu_ticks.0
        let sys = cpuInfo.cpu_ticks.1
        let idle = cpuInfo.cpu_ticks.2
        let nice = cpuInfo.cpu_ticks.3

        defer {
            prevUserTicks = user
            prevSysTicks = sys
            prevIdleTicks = idle
            prevNiceTicks = nice
            hasPrevCPUSample = true
        }

        guard hasPrevCPUSample else { return 0 }

        let dUser = Double(user &- prevUserTicks)
        let dSys = Double(sys &- prevSysTicks)
        let dIdle = Double(idle &- prevIdleTicks)
        let dNice = Double(nice &- prevNiceTicks)
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return 0 }
        let busy = dUser + dSys + dNice
        return min(max(Int(((busy / total) * 100.0).rounded()), 0), 100)
    }

    private func sampleMemoryUsedGB(fallbackTotalGB: Double) -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var vmStats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pageSize = Double(vm_kernel_page_size)
        let usedPages = Double(vmStats.active_count)
            + Double(vmStats.wire_count)
            + Double(vmStats.compressor_page_count)
        let usedGB = (usedPages * pageSize) / (1024.0 * 1024.0 * 1024.0)
        return min(max(usedGB, 0), fallbackTotalGB)
    }

    // MARK: - Token Telemetry Parser for Gemini / agy CLI

    private static let tokenSuffixRegex = try? NSRegularExpression(
        pattern: #"([0-9]+(?:\.[0-9]+)?)\s*([km])?\s*tokens?"#,
        options: [.caseInsensitive]
    )
    private static let tokenPrefixRegex = try? NSRegularExpression(
        pattern: #"tokens?\s*[:=]\s*([0-9][0-9,]*)(?:\s*([km]))?"#,
        options: [.caseInsensitive]
    )
    private static let contextSuffixRegex = try? NSRegularExpression(
        pattern: #"([0-9]{1,3}(?:\.[0-9]+)?)%\s*(?:context|ctx)"#,
        options: [.caseInsensitive]
    )
    private static let contextPrefixRegex = try? NSRegularExpression(
        pattern: #"(?:context|ctx)\s*[:=]?\s*([0-9]{1,3}(?:\.[0-9]+)?)%"#,
        options: [.caseInsensitive]
    )
    private static let modelRegex = try? NSRegularExpression(
        pattern: #"(gemini-[a-z0-9.\-]+)"#,
        options: [.caseInsensitive]
    )

    static func parseTokenTelemetry(from text: String) -> TokenTelemetrySample {
        guard !text.isEmpty else {
            return TokenTelemetrySample(tokens: nil, contextPercent: nil, model: nil)
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        var parsedTokens: Int?
        if let regex = tokenSuffixRegex,
           let match = regex.matches(in: text, options: [], range: fullRange).last,
           match.numberOfRanges >= 2 {
            let numStr = nsText.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
            let unitRange = match.numberOfRanges >= 3 ? match.range(at: 2) : NSRange(location: NSNotFound, length: 0)
            let unit = unitRange.location != NSNotFound ? nsText.substring(with: unitRange).lowercased() : ""
            if let value = Double(numStr) {
                let multiplier: Double = unit == "m" ? 1_000_000 : (unit == "k" ? 1_000 : 1)
                parsedTokens = Int((value * multiplier).rounded())
            }
        }
        if parsedTokens == nil,
           let regex = tokenPrefixRegex,
           let match = regex.matches(in: text, options: [], range: fullRange).last,
           match.numberOfRanges >= 2 {
            let numStr = nsText.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
            let unitRange = match.numberOfRanges >= 3 ? match.range(at: 2) : NSRange(location: NSNotFound, length: 0)
            let unit = unitRange.location != NSNotFound ? nsText.substring(with: unitRange).lowercased() : ""
            if let value = Double(numStr) {
                let multiplier: Double = unit == "m" ? 1_000_000 : (unit == "k" ? 1_000 : 1)
                parsedTokens = Int((value * multiplier).rounded())
            }
        }

        var parsedContext: Double?
        if let regex = contextSuffixRegex,
           let match = regex.matches(in: text, options: [], range: fullRange).last,
           match.numberOfRanges >= 2,
           let pct = Double(nsText.substring(with: match.range(at: 1))),
           pct >= 0 && pct <= 100 {
            parsedContext = pct
        } else if let regex = contextPrefixRegex,
                  let match = regex.matches(in: text, options: [], range: fullRange).last,
                  match.numberOfRanges >= 2,
                  let pct = Double(nsText.substring(with: match.range(at: 1))),
                  pct >= 0 && pct <= 100 {
            parsedContext = pct
        }

        var parsedModel: String?
        if let regex = modelRegex,
           let match = regex.matches(in: text, options: [], range: fullRange).last,
           match.numberOfRanges >= 2 {
            parsedModel = nsText.substring(with: match.range(at: 1)).lowercased()
        }

        return TokenTelemetrySample(tokens: parsedTokens, contextPercent: parsedContext, model: parsedModel)
    }

    // Fast zero-subprocess CWD lookup via libproc
    private static func currentWorkingDirectory(for pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        // Check deepest foreground child first if available, else the shell itself
        let targetPID = deepestChildPID(of: pid) ?? pid
        return procCWD(pid: targetPID) ?? procCWD(pid: pid)
    }

    private static func procCWD(pid: pid_t) -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard result == size else { return nil }
        return withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                let path = String(cString: cstr)
                return path.isEmpty ? nil : path
            }
        }
    }

    nonisolated static func descendantPIDs(rootedAt rootPID: pid_t, includeRoot: Bool = true) -> [pid_t] {
        guard rootPID > 0 else { return [] }
        let estCount = proc_listallpids(nil, 0)
        guard estCount > 0 else {
            return includeRoot ? [rootPID] : []
        }

        var pids = [pid_t](repeating: 0, count: Int(estCount) + 64)
        let actualCount = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(buf.count * MemoryLayout<pid_t>.stride))
        }
        guard actualCount > 0 else {
            return includeRoot ? [rootPID] : []
        }

        var childrenMap: [pid_t: [pid_t]] = [:]
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        for i in 0..<min(Int(actualCount), pids.count) {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var info = proc_bsdinfo()
            let readBytes = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, bsdSize)
            if readBytes == bsdSize {
                childrenMap[pid_t(info.pbi_ppid), default: []].append(pid)
            }
        }

        var result: [pid_t] = []
        var queue: [pid_t] = [rootPID]
        var visited: Set<pid_t> = [rootPID]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            result.append(current)
            for child in childrenMap[current, default: []] where !visited.contains(child) {
                visited.insert(child)
                queue.append(child)
            }
        }
        return includeRoot ? result : Array(result.dropFirst())
    }

    nonisolated static func reapProcessTree(shellPID: pid_t?, childFD: Int32) {
        if childFD >= 0 {
            let fgPGID = tcgetpgrp(childFD)
            if fgPGID > 1 {
                _ = kill(-fgPGID, SIGHUP)
            }
        }
        guard let rootPID = shellPID, rootPID > 1 else { return }
        let children = descendantPIDs(rootedAt: rootPID, includeRoot: false)
        for pid in children.reversed() where pid > 1 {
            _ = kill(pid, SIGHUP)
            _ = kill(pid, SIGTERM)
        }
        _ = kill(rootPID, SIGHUP)

        if !children.isEmpty {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
                for pid in children where pid > 1 {
                    if kill(pid, 0) == 0 {
                        _ = kill(pid, SIGKILL)
                    }
                }
            }
        }
    }

    private static func processTreePIDs(rootedAt rootPID: pid_t) -> [pid_t] {
        descendantPIDs(rootedAt: rootPID, includeRoot: true)
    }

    private static func deepestChildPID(of rootPID: pid_t) -> pid_t? {
        let tree = descendantPIDs(rootedAt: rootPID, includeRoot: true)
        return tree.last
    }

    /// Ports opened by anything in the shell's process tree or on its terminal.
    private static func listeningPorts(forShell rootPID: pid_t, table: PortScanner.ProcessTable) -> [Int] {
        let pids = processTreePIDs(rootedAt: rootPID) + table.pidsSharingTerminal(with: rootPID)
        return PortScanner.listeningPorts(pids: pids)
    }

    private static func gitDirty(at path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let statusOut = runCommand("/usr/bin/git", args: ["-C", path, "status", "--porcelain", "--untracked-files=no"]) ?? ""
        return !statusOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func runCommand(_ executable: String, args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

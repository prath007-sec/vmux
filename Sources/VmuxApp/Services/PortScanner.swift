import Foundation
import Darwin

/// Finds listening TCP ports by asking the kernel directly, with no subprocess.
enum PortScanner {
    /// One pass over the process table: which processes sit on which terminal device.
    struct ProcessTable: Sendable {
        var pidsByTerminal: [UInt32: [pid_t]] = [:]
        var terminalByPID: [pid_t: UInt32] = [:]

        /// Every process attached to the same terminal as `pid`, including daemons that
        /// have left its process tree but kept the terminal.
        func pidsSharingTerminal(with pid: pid_t) -> [pid_t] {
            guard let device = terminalByPID[pid] else { return [] }
            return pidsByTerminal[device] ?? []
        }
    }

    /// `e_tdev` for a process with no controlling terminal.
    private static let noTerminal = UInt32.max

    static func processTable() -> ProcessTable {
        var table = ProcessTable()
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return table }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(buf.count * MemoryLayout<pid_t>.stride))
        }
        guard count > 0 else { return table }
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize else { continue }
            let device = info.e_tdev
            guard device != noTerminal, device != 0 else { continue }
            table.pidsByTerminal[device, default: []].append(pid)
            table.terminalByPID[pid] = device
        }
        return table
    }

    /// Listening TCP ports held open by any of `pids`, sorted and de-duplicated.
    static func listeningPorts(pids: [pid_t]) -> [Int] {
        var ports: Set<Int> = []
        for pid in Set(pids) where pid > 0 {
            ports.formUnion(listeningPorts(pid: pid))
        }
        return ports.sorted()
    }

    private static func listeningPorts(pid: pid_t) -> Set<Int> {
        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        // Leave room for descriptors opened between the two calls.
        let capacity = Int(needed) / fdStride + 16
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let used = fds.withUnsafeMutableBufferPointer { buf -> Int32 in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buf.baseAddress, Int32(buf.count * fdStride))
        }
        guard used > 0 else { return [] }

        var ports: Set<Int> = []
        let socketInfoSize = Int32(MemoryLayout<socket_fdinfo>.stride)
        for fd in fds.prefix(Int(used) / fdStride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, socketInfoSize) == socketInfoSize else {
                continue
            }
            guard info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            // The kernel stores the port in network byte order in the low 16 bits.
            let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport)))
            if port > 0 {
                ports.insert(port)
            }
        }
        return ports
    }
}

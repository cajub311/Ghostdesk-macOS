import Foundation

/// What is running, straight from the kernel. Far cheaper than starting `ps` and `lsof` every few seconds.
struct Proc {
    let pid: Int, parent: Int, tty: String, started: Date

    static func all() -> [Int: Proc] {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [:] }
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 64)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 3, &list, &size, nil, 0) == 0 else { return [:] }
        var names: [dev_t: String] = [:], out: [Int: Proc] = [:]
        for k in list.prefix(size / MemoryLayout<kinfo_proc>.stride) where Int32(k.kp_proc.p_stat) != SZOMB {
            let d = k.kp_eproc.e_tdev, t = k.kp_proc.p_un.__p_starttime
            if d != -1, names[d] == nil { names[d] = devname(d, S_IFCHR).map { String(cString: $0) } }
            let pid = Int(k.kp_proc.p_pid)
            out[pid] = Proc(pid: pid, parent: Int(k.kp_eproc.e_ppid), tty: d == -1 ? "" : names[d] ?? "",
                            started: Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6))
        }
        return out
    }

    /// The command line, and the few named settings asked for.
    static func command(_ pid: Int, env wanted: [String] = []) -> (args: [String], env: [String: String]) {
        var mib = [CTL_KERN, KERN_PROCARGS2, Int32(pid)], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return ([], [:]) }
        var b = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &b, &size, nil, 0) == 0, size > 4 else { return ([], [:]) }
        let n = b.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        var i = 4, args: [String] = [], env: [String: String] = [:]
        func next() -> String {
            let from = i
            while i < size, b[i] != 0 { i += 1 }
            defer { i += 1 }
            return String(decoding: b[from..<min(i, size)], as: UTF8.self)
        }
        _ = next() // the program's path, padded with zeros
        while i < size, b[i] == 0 { i += 1 }
        while args.count < n, i < size { args.append(next()) }
        while !wanted.isEmpty, i < size {
            let kv = next().split(separator: "=", maxSplits: 1)
            if kv.count == 2, wanted.contains(String(kv[0])) { env[String(kv[0])] = String(kv[1]) }
        }
        return (args, env)
    }

    static func path(_ pid: Int) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(Int32(pid), &b, 4096) > 0 ? String(cString: b) : ""
    }

    static func folder(_ pid: Int) -> String {
        var v = proc_vnodepathinfo()
        let n = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(Int32(pid), PROC_PIDVNODEPATHINFO, 0, &v, n) == n else { return "" }
        return withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }

    /// Files a program has open right now.
    static func files(_ pid: Int) -> [String] {
        let one = MemoryLayout<proc_fdinfo>.stride
        let room = Int(proc_pidinfo(Int32(pid), PROC_PIDLISTFDS, 0, nil, 0)) / one
        guard room > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: room)
        let got = Int(proc_pidinfo(Int32(pid), PROC_PIDLISTFDS, 0, &fds, Int32(room * one))) / one
        return fds.prefix(max(0, got)).compactMap { f in
            guard f.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var v = vnode_fdinfowithpath()
            let n = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(Int32(pid), f.proc_fd, PROC_PIDFDVNODEPATHINFO, &v, n) == n else { return nil }
            return withUnsafeBytes(of: &v.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        }
    }
}

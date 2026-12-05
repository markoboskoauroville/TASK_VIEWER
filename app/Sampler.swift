// Sampler.swift: what runs and how much processor each uses. libproc and the kernel tables only: no ps, no top.
// Per process: proc_pidinfo total CPU time, differenced between two samples (exact). Processes of other users cannot be
// read that way (WindowServer, coreaudiod ...): for those nothing can be read, they are summed in one line.
// Total: host_processor_info, all cores. Everything is "percent of ONE core" here; the window divides by the core count.
import Foundation
import Darwin
import AppKit

struct PidKey: Hashable { var pid: Int32; var start: Int }
struct Ident { var key: String; var name: String; var appPath: String? }
struct Entry { var key: String; var name: String; var appPath: String?; var cores: Double; var rss: UInt64; var procs: Int }
struct Sample { var entries: [Entry]; var totalMachine: Double; var ncpu: Int }

final class Sampler {
    private var prevNs: [Int32: UInt64] = [:]
    private var prevWall: UInt64 = 0
    private var idents: [PidKey: Ident] = [:]       // (pid, start time) -> who, asked once per process
    private var tickNo = 0
    private var prevTicks: [UInt32] = []
    private var timebase = mach_timebase_info_data_t(numer: 1, denom: 1)
    private var bundleNames: [String: String] = [:]
    private let home = NSHomeDirectory()

    init() { mach_timebase_info(&timebase) }

    func sample() -> Sample {
        let wall = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let dt = prevWall == 0 ? 0 : Double(wall - prevWall) / 1e9
        var nowNs: [Int32: UInt64] = [:]
        nowNs.reserveCapacity(prevNs.count + 64)
        var groups: [String: Entry] = [:]
        groups.reserveCapacity(256)
        var live = Set<PidKey>()
        live.reserveCapacity(idents.count + 64)
        tickNo += 1
        for p in allProcs() {
            let pid = p.kp_proc.p_pid
            if pid < 0 { continue }
            let start = Int(p.kp_proc.p_starttime.tv_sec)
            let ck = PidKey(pid: pid, start: start)
            live.insert(ck)
            var cores = 0.0
            var rss: UInt64 = 0
            var ti = proc_taskinfo()
            let sz = Int32(MemoryLayout<proc_taskinfo>.size)
            let readable = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, sz) == sz
            if readable {
                let ticks = ti.pti_total_user &+ ti.pti_total_system
                let ns = ticks &* UInt64(timebase.numer) / UInt64(timebase.denom)
                nowNs[pid] = ns
                if dt > 0, let was = prevNs[pid], ns >= was { cores = Double(ns - was) / (dt * 1e9) * 100 }
                rss = ti.pti_resident_size
            }
            var id: Ident
            if let c = idents[ck], !(c.key.hasPrefix("claude:") && tickNo % 5 == 0) { id = c } else {
                id = identify(pid: pid, comm: comm(p))      // a Claude session's name can change: asked every time
                idents[ck] = id
            }
            if var e = groups[id.key] { e.cores += cores; e.rss += rss; e.procs += 1; groups[id.key] = e }
            else { groups[id.key] = Entry(key: id.key, name: id.name, appPath: id.appPath, cores: cores, rss: rss, procs: 1) }
        }
        if tickNo % 10 == 0 { idents = idents.filter { live.contains($0.key) } }
        prevNs = nowNs
        prevWall = wall
        let (tot, n) = machineTotal()
        return Sample(entries: Array(groups.values), totalMachine: tot, ncpu: n)
    }

    // MARK: the kernel's process table
    private func allProcs() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0 else { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride + 32
        var list = [kinfo_proc](repeating: kinfo_proc(), count: count)
        size = count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &list, &size, nil, 0) == 0 else { return [] }
        return Array(list.prefix(size / MemoryLayout<kinfo_proc>.stride))
    }

    private func comm(_ p: kinfo_proc) -> String {
        var c = p.kp_proc.p_comm
        return withUnsafePointer(to: &c) {
            $0.withMemoryRebound(to: CChar.self, capacity: 17) { String(cString: $0) }
        }
    }

    // MARK: total over all cores
    private func machineTotal() -> (Double, Int) {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t? = nil
        var infoCount: mach_msg_type_number_t = 0
        let r = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard r == KERN_SUCCESS, let info = info else { return (0, ProcessInfo.processInfo.processorCount) }
        let states = Int(CPU_STATE_MAX)
        var now: [UInt32] = []
        for i in 0..<(Int(cpuCount) * states) { now.append(UInt32(bitPattern: info[i])) }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        var busy: UInt64 = 0, all: UInt64 = 0
        if prevTicks.count == now.count {
            for c in 0..<Int(cpuCount) {
                for s in 0..<states {
                    let d = UInt64(now[c * states + s] &- prevTicks[c * states + s])
                    all += d
                    if s != Int(CPU_STATE_IDLE) { busy += d }
                }
            }
        }
        prevTicks = now
        return (all == 0 ? 0 : Double(busy) / Double(all) * 100, Int(cpuCount))
    }

    // MARK: who is this process
    private func pidPath(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    private func argv(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 8 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        var argc: Int32 = 0
        memcpy(&argc, buf, 4)
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }
        while i < size && buf[i] == 0 { i += 1 }
        var out: [String] = []
        while i < size && out.count < Int(argc) {
            var j = i
            while j < size && buf[j] != 0 { j += 1 }
            out.append(String(decoding: buf[i..<j], as: UTF8.self))
            i = j + 1
        }
        return out
    }

    private func appName(_ path: String) -> String {
        if let n = bundleNames[path] { return n }
        var n = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        if let b = Bundle(path: path) {
            n = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (b.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? n
        }
        bundleNames[path] = n
        return n
    }

    private func identify(pid: Int32, comm: String) -> Ident {
        let path = pidPath(pid)
        let exe = path.map { ($0 as NSString).lastPathComponent } ?? comm
        let low = exe.lowercased()
        // Claude Code: the session's own name
        if low == "claude" || (path ?? "").contains("/claude/versions/") {
            var name = "Claude Code"
            let f = "\(home)/.claude/sessions/\(pid).json"
            if let d = FileManager.default.contents(atPath: f),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if let n = j["name"] as? String, !n.isEmpty { name = "Claude Code: " + n }
                else if let cwd = j["cwd"] as? String { name = "Claude Code: " + (cwd as NSString).lastPathComponent }
            }
            return Ident(key: "claude:\(pid)", name: name, appPath: nil)
        }
        // a script runner: the script is the name
        if Names.interpreters.contains(where: { low.hasPrefix($0) }) {
            let a = argv(pid)
            var script = "", i = 1
            while i < a.count {
                if a[i] == "-m", i + 1 < a.count { script = a[i + 1]; break }
                if a[i] == "-c" { script = "command"; break }
                if !a[i].hasPrefix("-") { script = (a[i] as NSString).lastPathComponent; break }
                i += 1
            }
            let kind = low.hasPrefix("python") ? "python" : low.hasPrefix("node") ? "node" : low.hasPrefix("bash") || low == "sh" || low == "zsh" ? "shell" : low
            let name = script.isEmpty ? exe : (Names.scripts[script] ?? "\(script) (\(kind))")
            return Ident(key: "s:" + name, name: name, appPath: nil)
        }
        // an application: one line for the app and all its helpers
        if let p = path, let r = p.range(of: ".app/") ?? (p.hasSuffix(".app") ? p.range(of: ".app") : nil) {
            let appPath = String(p[p.startIndex..<r.upperBound])
            let clean = appPath.hasSuffix("/") ? String(appPath.dropLast()) : appPath
            var name = appName(clean)
            if let rule = Names.withArgs.first(where: { $0.who == name.lowercased() || $0.who == low }), argvHas(pid, rule.args) { name = rule.name }
            return Ident(key: "a:" + name, name: name, appPath: clean)
        }
        if let rule = Names.withArgs.first(where: { $0.who == low }), argvHas(pid, rule.args) {
            return Ident(key: "n:" + rule.name, name: rule.name, appPath: nil)
        }
        let name = Names.exe[low] ?? exe
        return Ident(key: "n:" + name, name: name, appPath: nil)
    }

    private func argvHas(_ pid: Int32, _ wanted: [String]) -> Bool {
        let a = argv(pid)
        return a.dropFirst().contains { wanted.contains($0) }
    }
}

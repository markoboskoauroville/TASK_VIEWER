// Model.swift: takes a sample every 2 seconds while the window is visible, smooths the numbers over a few samples and keeps
// the rows in a steady order (a line moves only when another is clearly bigger). Nothing runs while the window is hidden.
import Foundation
import AppKit
import SwiftUI

struct Row: Identifiable {
    var id: String
    var name: String
    var appPath: String?
    var cores: Double        // percent of ONE core (Activity Monitor's way)
    var rss: UInt64
    var procs: Int
}

final class Model: ObservableObject {
    @Published var rows: [Row] = []
    @Published var total: Double = 0        // percent of the whole machine
    @Published var ncpu: Int = ProcessInfo.processInfo.processorCount
    @Published var mode: String? = nil

    private let sampler = Sampler()
    private let queue = DispatchQueue(label: "viewer.sample", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var smooth: [String: Double] = [:]
    private var info: [String: Entry] = [:]
    private var order: [String] = []
    private var smoothTotal: Double? = nil
    private var icons: [String: NSImage] = [:]

    func setActive(_ on: Bool) {
        if on { start() } else { stop() }
    }

    private func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.2, repeating: 2.0)
        t.setEventHandler { [weak self] in
            guard let self = self else { return }
            let s = self.sampler.sample()
            let mode = Model.readMode()
            DispatchQueue.main.async { self.merge(s, mode: mode) }
        }
        timer = t
        t.resume()
    }

    private func stop() {
        timer?.cancel()
        timer = nil
    }

    func icon(_ path: String) -> NSImage {
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 22, height: 22)
        icons[path] = i
        return i
    }

    private func merge(_ s: Sample, mode: String?) {
        let a = 0.4
        // the part of the total that no line explains: system processes of other users (WindowServer ...) that macOS does
        // not let an ordinary app read one by one. Shown as one line, so the lines add up to the total.
        var entries = s.entries
        let rest = s.totalMachine * Double(s.ncpu) - entries.reduce(0.0) { $0 + $1.cores }
        entries.append(Entry(key: "~rest", name: "System and other users (cannot be read one by one)", appPath: nil, cores: max(0, rest), rss: 0, procs: 0))
        var seen = Set<String>()
        for e in entries {
            seen.insert(e.key)
            smooth[e.key] = (smooth[e.key].map { $0 * (1 - a) + e.cores * a }) ?? e.cores
            info[e.key] = e
        }
        for k in Array(smooth.keys) where !seen.contains(k) {
            let v = smooth[k]! * (1 - a)
            if v < 0.05 { smooth[k] = nil; info[k] = nil } else { smooth[k] = v }
        }
        smoothTotal = (smoothTotal.map { $0 * (1 - a) + s.totalMachine * a }) ?? s.totalMachine
        // which lines show: something is using the processor, or it is an application that is open
        var openApps = Set<String>()
        for r in NSWorkspace.shared.runningApplications where r.activationPolicy == .regular {
            if let p = r.bundleURL?.path { openApps.insert(p) }
        }
        let visible = smooth.keys.filter { k in
            (smooth[k] ?? 0) >= 0.1 || (info[k]?.appPath.map { openApps.contains($0) } ?? false)
        }
        let vis = Set(visible)
        order = order.filter { vis.contains($0) }
        let known = Set(order)
        let fresh = visible.filter { !known.contains($0) }.sorted { (smooth[$0] ?? 0) > (smooth[$1] ?? 0) }
        let wasEmpty = order.isEmpty
        order += fresh
        if wasEmpty { order.sort { (smooth[$0] ?? 0) > (smooth[$1] ?? 0) } }
        // a line climbs only when it is clearly bigger than the one above it
        var guardCount = 0, changed = true
        while changed && guardCount < 60 {
            changed = false; guardCount += 1
            var i = 1
            while i < order.count {
                let up = smooth[order[i - 1]] ?? 0, me = smooth[order[i]] ?? 0
                if me > up * 1.3 + 1.0 { order.swapAt(i - 1, i); changed = true }
                i += 1
            }
        }
        let out: [Row] = order.prefix(80).compactMap { k in
            guard let e = info[k] else { return nil }
            return Row(id: k, name: e.name, appPath: e.appPath, cores: smooth[k] ?? 0, rss: e.rss, procs: e.procs)
        }
        rows = out
        total = smoothTotal ?? 0
        ncpu = s.ncpu
        self.mode = mode
    }

    /// The resource dispatcher (record / render / normal) is built elsewhere; if it writes a state file under ~/.mantra,
    /// show it, read only. No file: nothing shown.
    static func readMode() -> String? {
        let dir = NSHomeDirectory() + "/.mantra"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        for f in files.sorted() where f.lowercased().hasPrefix("dispatcher") && !f.hasSuffix(".lock") {
            guard let d = FileManager.default.contents(atPath: dir + "/" + f) else { continue }
            if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                for k in ["mode", "state", "profile", "current"] { if let v = j[k] as? String, !v.isEmpty { return v } }
            } else if let t = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let first = t.split(separator: "\n").first, !first.isEmpty {
                return String(first.prefix(60))
            }
        }
        return nil
    }
}

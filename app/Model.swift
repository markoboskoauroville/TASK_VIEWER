// Model.swift: takes a sample every 2 seconds while the window is visible, smooths the numbers over a few samples and keeps
// the rows in a steady order (a line moves only when another is clearly bigger). Nothing runs while the window is hidden.
import Foundation
import AppKit
import SwiftUI

struct Row: Identifiable, Equatable {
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
    private var openApps = Set<String>()   // open applications, asked of LaunchServices only every 10 s (it is an XPC call per app)
    private var tick = 0
    private var n = 0
    private var lastMode: String? = nil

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
            self.n += 1
            if self.n % 5 == 1 { self.lastMode = Model.readMode() }
            let mode = self.lastMode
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
        // drawn once into a fixed 44 x 44 pixel picture: SwiftUI then only blits it, it never re-renders the app icon
        let src = NSWorkspace.shared.icon(forFile: path)
        let out = NSImage(size: NSSize(width: 22, height: 22))
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 44, pixelsHigh: 44, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = NSSize(width: 22, height: 22)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            src.draw(in: NSRect(x: 0, y: 0, width: 22, height: 22), from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            out.addRepresentation(rep)
        } else { return src }
        icons[path] = out
        return out
    }

    private func merge(_ s: Sample, mode: String?) {
        let a = 0.4
        // the part of the total that no line explains: system processes of other users (WindowServer ...) that macOS does
        // not let an ordinary app read one by one. Shown as one line, so the lines add up to the total.
        var entries = s.entries
        let rest = s.totalMachine * Double(s.ncpu) - entries.reduce(0.0) { $0 + $1.cores }
        entries.append(Entry(key: "~rest", name: "System and other users", appPath: nil, cores: max(0, rest), rss: 0, procs: 0))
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
        if tick % 5 == 0 {
            var apps = Set<String>()
            for r in NSWorkspace.shared.runningApplications where r.activationPolicy == .regular {
                if let p = r.bundleURL?.path { apps.insert(p) }
            }
            openApps = apps
        }
        tick += 1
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
        // publish only what the eye can see change: the shown numbers, not the raw ones
        func shown(_ r: Row) -> Row { var c = r; c.cores = (r.cores * 10).rounded() / 10; c.rss = r.rss / 1_048_576; return c }
        if out.map(shown) != rows.map(shown) { rows = out }
        let t = (( smoothTotal ?? 0)).rounded()
        if t != total { total = t }
        if ncpu != s.ncpu { ncpu = s.ncpu }
        if self.mode != mode { self.mode = mode }
    }

    /// The resource dispatcher (`dispatch`, repo DISPATCH_PRIVATE) writes ~/.mantra/dispatch/state.json: "mode" (record / normal / auto ...)
    /// and "mode_by". Read only, one small file, every 10 s. No file: nothing shown.
    private static var modeStamp: Date? = nil
    private static var modeCache: String? = nil
    static func readMode() -> String? {
        let path = NSHomeDirectory() + "/.mantra/dispatch/state.json"
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if stamp != nil && stamp == modeStamp { return modeCache }      // unchanged: not read again
        modeStamp = stamp
        guard let d = FileManager.default.contents(atPath: path),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let m = j["mode"] as? String, !m.isEmpty else { modeCache = nil; return nil }
        if let by = j["mode_by"] as? String, !by.isEmpty { modeCache = "\(m), set by \(by)" } else { modeCache = m }
        return modeCache
    }
}

// View.swift: the house first row (ON OFF · name · TOP ✕), one summary, one list. Viewer only: nothing here changes anything.
import SwiftUI
import AppKit

enum Ink {
    static let bg = Color(white: 0.09)
    static let text = Color(white: 0.92)
    static let grey = Color(white: 0.55)
    static let faint = Color(white: 0.30)
    static let green = Color(red: 0.30, green: 0.85, blue: 0.45)
    static let amber = Color(red: 0.95, green: 0.70, blue: 0.20)
    static let track = Color(white: 0.17)
}

/// ON OFF · the name · TOP ✕ (MANTRA_MANIFEST swift-apps.md)
struct TopRow: View {
    @AppStorage("onTop") private var onTop = false
    var body: some View {
        ZStack {
            Text("Task Viewer").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.text)
            HStack(spacing: 10) {
                Text("ON").foregroundStyle(Ink.green)
                Text("OFF").foregroundStyle(Ink.grey)
                    .contentShape(Rectangle()).onTapGesture { NSApp.terminate(nil) }
                    .accessibilityLabel("Off").accessibilityAddTraits(.isButton)
                    .help("OFF quits Task Viewer")
                Spacer()
                Text("TOP").foregroundStyle(onTop ? Ink.green : Ink.grey)
                    .contentShape(Rectangle()).onTapGesture { onTop.toggle(); TopRow.float(onTop) }
                    .accessibilityLabel("Top").accessibilityAddTraits(.isButton)
                    .help("Always on top: green, the window stays above every other window")
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.grey)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
                    .onTapGesture { AppDelegate.shared?.window.orderOut(nil) }
                    .accessibilityLabel("Close window").accessibilityAddTraits(.isButton)
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced))
        }
        .frame(height: 30)
    }
    static func float(_ on: Bool) { AppDelegate.shared?.window.level = on ? .floating : .normal; AppDelegate.shared?.enforceOneTitle() }
}

struct ViewerView: View {
    @ObservedObject var model: Model
    var body: some View {
        let top = max(((model.rows.map { $0.cores / Double(model.ncpu) }.max() ?? 0) / 2.5).rounded(.up) * 2.5, 5)
        VStack(spacing: 0) {
            TopRow().padding(.horizontal, 14).padding(.top, 8)
            Summary(model: model).padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
            Divider().overlay(Ink.faint)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { r in
                        LineView(row: r, ncpu: model.ncpu, scale: top, icon: r.appPath.map { model.icon($0) }).equatable()
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
            }
        }
        .background(Ink.bg)
        .preferredColorScheme(.dark)
    }
}

struct Summary: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("CPU in use").font(.system(size: 13)).foregroundStyle(Ink.grey)
                Text(String(format: "%.0f %%", model.total)).font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(Ink.text)
                Text("of the whole Mac").font(.system(size: 13)).foregroundStyle(Ink.grey)
                Spacer()
                if let m = model.mode { Text("Mode: \(m)").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.amber) }
            }
            Bar(fraction: model.total / 100, color: Ink.green).frame(height: 5)
            Text("Each line is its share of the whole Mac: all \(model.ncpu) cores together are 100 %. Hover a line for the per-core figure.")
                .font(.system(size: 11)).foregroundStyle(Ink.grey).fixedSize(horizontal: false, vertical: true)
        }
        .help(String(format: "%.0f %% of the whole Mac = %.0f %% in Activity Monitor's way (one core is 100 %%, this Mac has %d cores, so up to %d %%)",
                     model.total, model.total * Double(model.ncpu), model.ncpu, model.ncpu * 100))
    }
}

struct LineView: View, Equatable {
    static func == (a: LineView, b: LineView) -> Bool { a.row == b.row && a.ncpu == b.ncpu && a.scale == b.scale }
    let row: Row
    let ncpu: Int
    let scale: Double
    let icon: NSImage?
    var body: some View {
        let pct = row.cores / Double(ncpu)
        HStack(spacing: 8) {
            Group {
                if let i = icon { Image(nsImage: i).resizable() }
                else { Image(systemName: "gearshape").resizable().scaledToFit().padding(3).foregroundStyle(Ink.faint) }
            }
            .frame(width: 22, height: 22)
            Text(row.name).font(.system(size: 13)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.rss > 0 ? Fmt.bytes(row.rss) : "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.grey)
                .frame(width: 62, alignment: .trailing)
            Text(String(format: "%.1f %%", pct)).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.text)
                .frame(width: 58, alignment: .trailing)
            Bar(fraction: pct / scale, color: Ink.green).frame(width: 90, height: 4)
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .help(row.id == "~rest" ? "Processes macOS does not let an ordinary app read one by one (WindowServer, coreaudiod and other system or other-user processes), plus very short-lived ones. This line is the total minus every line above, so the lines add up." : String(format: "%@: %.0f %% of one core (Activity Monitor's way), %.1f %% of the whole Mac%@",
                     row.name, row.cores, pct, row.procs > 1 ? ", \(row.procs) processes added up" : ""))
    }
}

struct Bar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.track)
                Capsule().fill(color).frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
    }
}

enum Fmt {
    static func bytes(_ b: UInt64) -> String {
        let mb = Double(b) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}

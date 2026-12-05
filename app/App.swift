// Task Viewer (Mantra): what runs on this Mac and how much processor each uses. Marko, 5.12.2026: "It shows me what is
// running and what percentage of processor it is using. Just a viewer, a simple one." It only looks: it never kills,
// pauses or changes anything. Nothing starts at login; the Star opens it; while its window is hidden it samples nothing.
import AppKit
import SwiftUI

let VERSION = 4
let APP_NAME = "Task Viewer (Mantra)"

@main
struct Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var shared: AppDelegate?
    var window: NSWindow!
    let model = Model()

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                         styleMask: [.titled, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = APP_NAME
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.minSize = NSSize(width: 420, height: 260)
        w.standardWindowButton(.closeButton)?.isHidden = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        let host = NSHostingView(rootView: ViewerView(model: model))
        host.sizingOptions = []          // the window keeps its size; the list scrolls
        w.contentView = host
        w.delegate = self
        if !w.setFrameUsingName("TaskViewerMain") {
            // first start: small, in the upper right corner of the last (external) screen
            let v = (NSScreen.screens.last ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
            w.setFrame(NSRect(x: v.maxX - 460 - 12, y: v.maxY - 560 - 12, width: 460, height: 560), display: false)
        }
        w.setFrameAutosaveName("TaskViewerMain")
        window = w
        w.orderFrontRegardless()
        if UserDefaults.standard.bool(forKey: "onTop") { w.level = .floating }
        enforceOneTitle()
        DispatchQueue.main.async { self.enforceOneTitle() }
        model.setActive(true)
        Updater.checkAtStart()
    }

    /// one title only (MANTRA_MANIFEST modules/one-title-only.md): the system title is never drawn
    func enforceOneTitle() {
        guard let w = window else { return }
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        if let bar = w.standardWindowButton(.closeButton)?.superview {
            for v in bar.subviews { if let t = v as? NSTextField, t.stringValue == w.title { t.isHidden = true } }
        }
    }

    func windowDidBecomeKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResignKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResize(_ n: Notification) { enforceOneTitle() }
    func windowDidEnterFullScreen(_ n: Notification) { enforceOneTitle() }
    func windowDidExitFullScreen(_ n: Notification) { enforceOneTitle() }
    /// nothing is sampled while the window is hidden or fully covered
    func windowDidChangeOcclusionState(_ n: Notification) { model.setActive(window.occlusionState.contains(.visible)) }

    // the X only hides the window, the app stays ON; a click on the Dock icon or the Star brings it back
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.orderFrontRegardless(); model.setActive(true); return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

import AppKit
import SwiftUI

/// The full event panel as a small window under the menu bar, for "Dettagli" in the Live Activity.
/// Like a menu, it goes away when you click elsewhere or press Esc.
@MainActor
final class EventWindow: NSObject, NSWindowDelegate {
    static let shared = EventWindow()
    private var panel: NSPanel?
    private var top: CGFloat = 0

    func show(eventID: String, monitor: EventMonitor) {
        panel?.orderOut(nil)
        let host = NSHostingController(rootView: EventPanel(monitor: monitor, preferredID: eventID))
        host.safeAreaRegions = [] // the hidden title bar takes no room
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 200),
                             styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentViewController = host
        panel.delegate = self
        self.panel = panel

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 860)
        top = visible.maxY - 6
        panel.layoutIfNeeded()
        let width = panel.frame.width
        let x = min(max(mouse.x - width / 2, visible.minX + 8), visible.maxX - width - 8)
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: top))
        panel.makeKeyAndOrderFront(nil)
        log.info("Event window: shown, height \(Int(panel.frame.height))")
    }

    /// The panel's height follows its content (choosing another event): keep it hanging from the top.
    func windowDidResize(_ notification: Notification) {
        guard let panel, panel.isVisible, panel.frame.maxY != top else { return }
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
    }

    func windowDidResignKey(_ notification: Notification) {
        (notification.object as? NSPanel)?.orderOut(nil)
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

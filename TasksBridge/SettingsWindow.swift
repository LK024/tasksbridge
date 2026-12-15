import AppKit
import SwiftUI

/// TasksBridge's window (status and settings), managed directly so it can be opened from anywhere:
/// the menu, or reopening the app from Spotlight / Finder while it runs (even with the icon hidden).
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var host: NSHostingController<SettingsView>?

    func show(model: AppModel) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model, auth: model.auth, mcpAuth: model.mcpAuth))
            // The window is not resized automatically with the form (with every section expanded it could
            // outgrow the screen): it is sized in `fit`, and the columns scroll if they ever need to.
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.title = "TasksBridge"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false // reused next time
            window.contentMinSize = NSSize(width: Self.width, height: 400)
            window.contentMaxSize = NSSize(width: Self.width, height: CGFloat.greatestFiniteMagnitude)
            self.window = window
            self.host = host
        }
        guard let window else { return }
        if !window.isVisible { fit(window) }
        // A menu bar app is not active, and macOS 14+ treats a plain activate() as a polite request
        // that is often declined, leaving the window behind other apps. Force it to the front.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private static let width = 2 * SettingsView.columnWidth

    /// As tall as the taller column's content, but inside the screen's usable area; centred.
    /// The content is measured for real: the window is laid out (not shown) at the minimum height,
    /// and each column's scroll view reports how long its content is.
    private func fit(_ window: NSWindow) {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 860)
        window.setContentSize(NSSize(width: Self.width, height: 400))
        window.layoutIfNeeded()
        let columns = scrollViews(in: window.contentView).compactMap { $0.documentView?.frame.height }
        let needed = columns.max() ?? 680
        log.info("Settings columns: \(columns.map { Int($0) }), window content height \(Int(needed))")
        let frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: max(400, needed)))
        let height = min(frame.height, visible.height - 40)
        window.setFrame(NSRect(x: visible.midX - frame.width / 2, y: visible.midY - height / 2,
                               width: frame.width, height: height), display: false)
    }

    private func scrollViews(in view: NSView?) -> [NSScrollView] {
        guard let view else { return [] }
        if let scroll = view as? NSScrollView { return [scroll] }
        return view.subviews.flatMap { scrollViews(in: $0) }
    }
}

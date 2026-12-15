import AppKit
import SwiftUI

/// A small pill at the top of the screen confirming the "Sincronizza TasksBridge" command, since
/// Spotlight doesn't show the command's reply. It never takes focus or clicks, and fades out by itself.
@MainActor
final class SyncToast {
    static let shared = SyncToast()

    enum Style { case working, done, problem, event }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String, style: Style) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let host = NSHostingView(rootView: ToastView(text: text, style: style))
        panel.contentView = host
        let size = host.fittingSize
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 860)
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 4,
                              width: size.width, height: size.height), display: true)

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
        }

        hideTask?.cancel()
        guard style != .working else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(style == .problem ? 4 : 2.5))
            guard !Task.isCancelled, let panel = self?.panel else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.35; panel.animator().alphaValue = 0 }
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the pill draws its own
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}

struct ToastView: View {
    let text: String
    let style: SyncToast.Style

    var body: some View {
        HStack(spacing: 8) {
            switch style {
            case .working:
                ProgressView().controlSize(.small)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .problem:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .event:
                Image(systemName: "calendar").foregroundStyle(.secondary)
            }
            Text(text)
                .font(.callout.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .modifier(PillBackground())
        .padding(14) // room for the shadow
        .fixedSize()
    }
}

/// Liquid Glass on macOS 26 and later, a material capsule before.
private struct PillBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
        }
    }
}

import Foundation
import AppKit
import SwiftUI

public final class FloatingPanel: NSPanel {
    public var onResignKey: (() -> Void)?
    public var onCancel: (() -> Void)?
    private var suppressResignUntil: Date = .distantPast

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        animationBehavior = .utilityWindow
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    public override func resignKey() {
        super.resignKey()
        guard Date() >= suppressResignUntil else { return }
        onResignKey?()
    }

    /// Always computes fresh geometry centered on the screen containing the mouse cursor,
    /// activates the accessory app so keyboard input (Enter / arrows / Esc) immediately routes here,
    /// and never relies on persisted window frames.
    public func showCenteredOnActiveScreen(width: CGFloat = 880, height: CGFloat = 560) {
        suppressResignUntil = Date().addingTimeInterval(0.15)

        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let screen = targetScreen {
            let visible = screen.visibleFrame
            let w = min(width, max(560, visible.width - 48))
            let h = min(height, max(380, visible.height - 64))
            let x = visible.minX + (visible.width - w) / 2.0
            let y = visible.minY + (visible.height - h) * 0.62
            let frame = NSRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
            setFrame(frame, display: true)
        }

        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}

public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

@MainActor
public final class HUDToastController {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    public init() {}

    public func show(message: String, symbol: String = "checkmark.circle.fill", duration: TimeInterval = 1.8) {
        dismissWorkItem?.cancel()

        let contentView = HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            ZStack {
                VisualEffectBackground(material: .popover, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )

        let hosting = NSHostingView(rootView: contentView)
        let fitting = hosting.fittingSize
        let size = NSSize(width: min(max(fitting.width + 8, 180), 480), height: max(fitting.height + 4, 40))

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            p = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            self.panel = p
        }

        p.contentView = hosting
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let visible = screen?.visibleFrame {
            let x = visible.minX + (visible.width - size.width) / 2.0
            let y = visible.minY + 84
            p.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
        }

        p.alphaValue = 1.0
        p.orderFrontRegardless()

        let work = DispatchWorkItem { [weak p] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                p?.animator().alphaValue = 0.0
            }, completionHandler: {
                p?.orderOut(nil)
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

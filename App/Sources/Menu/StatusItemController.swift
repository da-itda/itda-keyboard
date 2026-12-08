import AppKit
import Combine
import SwiftUI

/// The menu bar icon and its panel. An AppKit status item rather than SwiftUI's
/// MenuBarExtra: that one sized the item to its symbol (39 pt for `keyboard`, the widest in
/// a crowded menu bar), and its width cannot be set. Here it is 22 pt, the icon scaled to fit.
@MainActor
final class StatusItemController {
    static private(set) var shared: StatusItemController?

    private let item = NSStatusBar.system.statusItem(withLength: 22)
    private let panel: NSPanel
    private var outsideClicks: Any?
    private var paused: AnyCancellable?

    static func install(model: AppModel) {
        shared = StatusItemController(model: model)
    }

    private init(model: AppModel) {
        let host = NSHostingView(rootView: MenuPanel(model: model)
            .clipShape(RoundedRectangle(cornerRadius: 12)))
        panel = NSPanel(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        item.button?.imagePosition = .imageOnly
        item.button?.target = self
        item.button?.action = #selector(toggle)
        paused = model.$isPaused.sink { [weak self] isPaused in
            self?.item.button?.image = Self.icon(paused: isPaused)
        }
    }

    /// The app's key with "잇" (Tools/make_icons.py) as a template image: a solid key with the
    /// glyph cut out and a line above its lower edge for depth; faint while paused.
    private static func icon(paused: Bool) -> NSImage? {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current else { return false }
            NSColor.black.withAlphaComponent(paused ? 0.4 : 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 16, height: 16), xRadius: 4, yRadius: 4).fill()
            context.compositingOperation = .clear
            NSBezierPath(rect: NSRect(x: 3, y: 13.4, width: 12, height: 0.9)).fill()
            // 잇 in the generator's units (top face centre at 0,0), scaled to the key.
            let scale: CGFloat = 0.026
            let point = { (x: CGFloat, y: CGFloat) in NSPoint(x: 9 + x * scale, y: 7.6 + y * scale) }
            let glyph = NSBezierPath()
            glyph.lineWidth = 56 * scale
            glyph.lineCapStyle = .round
            glyph.appendOval(in: NSRect(x: point(-62, -78).x - 64 * scale, y: point(-62, -78).y - 64 * scale,
                                        width: 128 * scale, height: 128 * scale))
            for (from, to) in [((112, -168), (112, 30)), ((8, 52), (-110, 158)), ((-28, 96), (112, 158))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                glyph.move(to: point(from.0, from.1))
                glyph.line(to: point(to.0, to.1))
            }
            NSColor.black.setStroke()
            glyph.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = paused ? "키보드잇다 일시정지" : "키보드잇다"
        return image
    }

    @objc private func toggle() {
        panel.isVisible ? close() : open()
    }

    private func open() {
        guard let button = item.button, let buttonWindow = button.window else { return }
        if let host = panel.contentView { panel.setContentSize(host.fittingSize) }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        var origin = CGPoint(x: anchor.midX - panel.frame.width / 2, y: anchor.minY - panel.frame.height - 6)
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - panel.frame.width - 8)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        button.highlight(true)
        // A click anywhere else closes it, as a menu would.
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        panel.orderOut(nil)
        item.button?.highlight(false)
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }
}

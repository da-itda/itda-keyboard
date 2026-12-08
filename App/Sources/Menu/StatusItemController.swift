import AppKit
import Combine
import KeyboardItdaEngine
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
        paused = model.$isPaused.combineLatest(model.$inputMode).sink { [weak self] isPaused, mode in
            self?.item.button?.image = Self.icon(paused: isPaused, mode: mode)
        }
    }

    /// Letters on the key, in Tools/make_icons.py's units (top face centre at 0,0): rings
    /// (centre, radius) and strokes. 키 Korean, K English, 잇 when the source is neither.
    private static let glyphs: [String: (rings: [(CGFloat, CGFloat, CGFloat)], strokes: [((CGFloat, CGFloat), (CGFloat, CGFloat))])] = [
        "itda": ([(-62, -78, 64)], [((112, -168), (112, 30)), ((8, 52), (-110, 158)), ((-28, 96), (112, 158))]),
        "ko": ([], [((-150, -140), (30, -140)), ((30, -140), (-50, 150)), ((-150, 10), (-6, 10)), ((115, -170), (115, 170))]),
        "en": ([], [((-95, -160), (-95, 160)), ((110, -160), (-85, 15)), ((-20, -40), (120, 160))]),
    ]

    /// The app's key (Tools/make_icons.py) as a template image: a solid key with the input
    /// mode's letter cut out and a line above its lower edge for depth; faint while paused.
    private static func icon(paused: Bool, mode: InputMode?) -> NSImage? {
        let name = mode == .korean ? "ko" : mode == .english ? "en" : "itda"
        guard let glyph = glyphs[name] else { return nil }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current else { return false }
            NSColor.black.withAlphaComponent(paused ? 0.4 : 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 16, height: 16), xRadius: 4, yRadius: 4).fill()
            context.compositingOperation = .clear
            NSBezierPath(rect: NSRect(x: 3, y: 13.4, width: 12, height: 0.9)).fill()
            let scale: CGFloat = 0.026
            let point = { (x: CGFloat, y: CGFloat) in NSPoint(x: 9 + x * scale, y: 7.6 + y * scale) }
            let path = NSBezierPath()
            path.lineWidth = 56 * scale
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for (x, y, radius) in glyph.rings {
                let centre = point(x, y)
                path.appendOval(in: NSRect(x: centre.x - radius * scale, y: centre.y - radius * scale,
                                           width: 2 * radius * scale, height: 2 * radius * scale))
            }
            for (from, to) in glyph.strokes {
                path.move(to: point(from.0, from.1))
                path.line(to: point(to.0, to.1))
            }
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = (paused ? "키보드잇다 일시정지" : "키보드잇다")
            + (mode == .korean ? ", 한글" : mode == .english ? ", 영어" : "")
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

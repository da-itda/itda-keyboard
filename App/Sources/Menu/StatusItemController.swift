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

    /// The keyboard symbol as a template image no wider than fits the 22 pt item.
    private static func icon(paused: Bool) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        guard let image = NSImage(systemSymbolName: paused ? "keyboard.badge.ellipsis" : "keyboard",
                                  accessibilityDescription: "키보드잇다")?.withSymbolConfiguration(configuration)
        else { return nil }
        let width: CGFloat = 18
        if image.size.width > width {
            image.size = CGSize(width: width, height: image.size.height * width / image.size.width)
        }
        image.isTemplate = true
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

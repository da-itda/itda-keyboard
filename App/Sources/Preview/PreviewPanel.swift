import AppKit
import KeyboardItdaEngine

/// A small label by the caret that shows, while a word is typed, what it will become at
/// the next space: 치명ㄷ typed for `claude` shows "A claude". Like the system's 한/A
/// indicator, it never takes focus or clicks.
@MainActor
final class PreviewPanel {
    private let panel: NSPanel
    private let badge = NSTextField(labelWithString: "")
    private let word = NSTextField(labelWithString: "")
    /// Caret lookups run here: an app may take up to the Accessibility timeout to answer,
    /// and the tap must not wait for that.
    private let lookup = DispatchQueue(label: "com.keyboarditda.mac.preview", qos: .userInteractive)
    /// Bumped on every change, so a late lookup does not bring back an old word.
    private var generation = 0

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 24),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 6
        background.layer?.masksToBounds = true

        badge.font = .systemFont(ofSize: 11, weight: .bold)
        badge.textColor = .secondaryLabelColor
        word.font = .systemFont(ofSize: 13, weight: .medium)
        word.textColor = .labelColor
        let row = NSStackView(views: [badge, word])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 9)
        row.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            row.topAnchor.constraint(equalTo: background.topAnchor),
            row.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])
        panel.contentView = background
    }

    /// - Parameters:
    ///   - text: the word as it will read after conversion.
    ///   - target: its language, shown as 한 or A.
    func show(_ text: String, in target: InputMode) {
        generation += 1
        let mine = generation
        let terminal = ScreenText.frontmostIsTerminal
        lookup.async { [weak self] in
            // A terminal's caret is its cursor, which full-screen programs put anywhere;
            // Ghostty does not report it at all. Its window's bottom edge is near the input.
            let caret = terminal ? nil : ScreenText.caretRect()
            let window = caret == nil ? ScreenText.focusedWindowFrame() : nil
            DispatchQueue.main.async {
                guard let self, mine == self.generation else { return }
                self.place(text, target, caret: caret, window: window)
            }
        }
    }

    func hide() {
        generation += 1
        panel.orderOut(nil)
    }

    private func place(_ text: String, _ target: InputMode, caret: CGRect?, window: CGRect?) {
        badge.stringValue = target == .korean ? "한" : "A"
        word.stringValue = text
        panel.setContentSize(panel.contentView!.fittingSize)
        let size = panel.frame.size

        // Accessibility gives top-left coordinates on the primary screen; AppKit counts up
        // from its bottom.
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return }
        let origin: NSPoint
        if let caret {
            origin = NSPoint(x: caret.minX, y: primaryHeight - caret.maxY - size.height - 4)
        } else if let window {
            origin = NSPoint(x: window.minX + 16, y: primaryHeight - window.maxY + 12)
        } else {
            return hide()
        }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }
}

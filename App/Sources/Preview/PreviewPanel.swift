import AppKit
import KeyboardItdaEngine

/// A small label by the caret. While a word is typed it shows what the word will become at
/// the next space (치명ㄷ typed for `claude` shows "A claude"); when the caret is taken back
/// to a word it shows the word read in the other language, for the switch. Like the
/// system's 한/A indicator, it never takes focus or clicks.
@MainActor
final class PreviewPanel {
    private let panel: NSPanel
    private let badge = NSTextField(labelWithString: "")
    private let word = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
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
        hint.font = .systemFont(ofSize: 11, weight: .regular)
        hint.textColor = .tertiaryLabelColor
        let row = NSStackView(views: [badge, word, hint])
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

    /// Where the label goes.
    enum Anchor {
        /// The caret the app reports through Accessibility.
        case caret
        /// A terminal's caret, found from the text around it (ScreenText.terminalCaret).
        case terminal(before: String, after: String, pendingColumns: Int)
    }

    /// - Parameters:
    ///   - text: the word as it would read in `target`.
    ///   - target: its language, shown as 한 or A.
    ///   - hint: a key to press, shown faintly after the word.
    func show(_ text: String, in target: InputMode, hint hintText: String = "", at anchor: Anchor) {
        generation += 1
        let mine = generation
        // Ghostty reports its text up to a second after drawing it: look again a few times
        // before settling for the window's corner.
        let retries: [Double]
        if case .terminal = anchor { retries = [0, 0.15, 0.4, 0.9] } else { retries = [0] }
        func attempt(_ index: Int) {
            lookup.async { [weak self] in
                let caret: CGRect? = switch anchor {
                case .caret: ScreenText.caretRect()
                case let .terminal(before, after, pending):
                    ScreenText.terminalCaret(before: before, after: after, pendingColumns: pending)
                }
                let window = caret == nil ? ScreenText.focusedWindowFrame() : nil
                DispatchQueue.main.async {
                    guard let self, mine == self.generation else { return }
                    if caret == nil, index + 1 < retries.count {
                        DispatchQueue.main.asyncAfter(deadline: .now() + retries[index + 1] - retries[index]) {
                            if mine == self.generation { attempt(index + 1) }
                        }
                        return
                    }
                    self.hint.stringValue = hintText
                    self.hint.isHidden = hintText.isEmpty
                    self.place(text, target, caret: caret, window: window)
                }
            }
        }
        attempt(0)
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
        guard let primary = NSScreen.screens.first?.frame else { return }
        let topLeft: CGRect
        if let caret {
            topLeft = PreviewPlacement.current.frame(of: size, caret: caret)
        } else if let window {
            // Nothing to go on but the window: its bottom edge is near a terminal's input.
            topLeft = CGRect(x: window.minX + 16, y: window.maxY - size.height - 12, width: size.width, height: size.height)
        } else {
            return hide()
        }
        var frame = NSRect(x: topLeft.minX, y: primary.height - topLeft.maxY, width: size.width, height: size.height)
        // Keep it on the screen the caret is on.
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }) {
            let visible = screen.visibleFrame
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        panel.setFrameOrigin(frame.origin)
        panel.orderFrontRegardless()
    }
}

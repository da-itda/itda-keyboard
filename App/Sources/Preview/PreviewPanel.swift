import AppKit
import KeyboardItdaEngine
import os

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
    /// Each lookup lets go of the screen text it read as soon as it is done.
    private let lookup = DispatchQueue(label: "com.keyboarditda.mac.preview", qos: .userInteractive,
                                       autoreleaseFrequency: .workItem)
    /// Bumped on every change, so a late lookup does not bring back an old word.
    private var generation = 0 {
        didSet { let now = generation; latest.withLock { $0 = now } }
    }
    /// `generation`, readable on the lookup queue: a lookup that keys typed since have made
    /// stale is skipped rather than read (in a terminal that is the whole screen's text).
    private let latest = OSAllocatedUnfairLock(initialState: 0)
    /// The label on screen now, with its key; nil when none shows.
    private(set) var showing: (text: String, hint: String)?
    /// The label asked for last and not hidden since, shown or still being placed (a
    /// terminal's caret can take up to a second to find).
    private(set) var asked: (text: String, hint: String)?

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

    /// - Parameter reassure: a word about to be fixed also says to keep typing.
    func show(_ label: TypingSession.Label, reassure: Bool = false) {
        let text = label.text, target = label.target, anchor = label.anchor
        // A label with no key to press is a word the space (or the next keys) will fix.
        let keepTyping = reassure && label.hint.isEmpty
        showing = nil
        asked = (text, label.hint)
        let hintText = keepTyping ? "그대로 치세요" : label.hint
        generation += 1
        let mine = generation
        // Ghostty reports its text up to a second after drawing it: look again a few times.
        // Where the caret cannot be found, there is no label: one at a corner of the screen
        // says nothing about the word.
        let retries: [Double]
        if case .terminal = anchor { retries = [0, 0.15, 0.4, 0.9] } else { retries = [0] }
        func attempt(_ index: Int) {
            lookup.async { [weak self, latest] in
                guard latest.withLock({ $0 }) == mine else { return }
                let found: (caret: CGRect?, note: String) = switch anchor {
                case .caret: ScreenText.caretLookup()
                case let .terminal(before, after, pending):
                    ScreenText.terminalCaret(before: before, after: after, pendingColumns: pending)
                        .map { ($0, "터미널 글자에서 찾음") } ?? (nil, "터미널 글자에서 못 찾음")
                }
                DispatchQueue.main.async {
                    guard let self, mine == self.generation else { return }
                    if found.caret == nil, index + 1 < retries.count {
                        DispatchQueue.main.asyncAfter(deadline: .now() + retries[index + 1] - retries[index]) {
                            if mine == self.generation { attempt(index + 1) }
                        }
                        return
                    }
                    self.hint.stringValue = hintText
                    self.hint.isHidden = hintText.isEmpty
                    self.hint.textColor = keepTyping ? .secondaryLabelColor : .tertiaryLabelColor
                    let frame = self.place(text, target, caret: found.caret)
                    self.showing = frame == nil ? nil : (text, label.hint)
                    DevTypingLog.write("말풍선 위치", [
                        "label": text, "kind": keepTyping ? "미리보기·그대로" : label.hint.isEmpty ? "미리보기" : label.hint == "⇥" ? "자동완성" : "⌘",
                        "source": found.note, "caret": found.caret.map { "\($0.integral)" } ?? "-",
                        "shownAt": frame.map { "\($0.integral)" } ?? "안 띄움",
                    ])
                }
            }
        }
        attempt(0)
    }

    #if DEBUG
    /// Shows and hides the label `n` times, unseen (fully transparent), for
    /// `--probe-label-cost`: what showing it costs in memory.
    func stress(_ n: Int, caret: CGRect) {
        panel.alphaValue = 0
        defer { hide(); panel.alphaValue = 1 }
        let words = ["안녕하세요", "github", "그대로", "claude", "키보드잇다"]
        for i in 0..<n {
            autoreleasepool {
                hint.stringValue = i % 2 == 0 ? "그대로 치세요" : "⌘"
                hint.isHidden = false
                place(words[i % words.count] + String(i % 7), i % 2 == 0 ? .korean : .english, caret: caret)
                RunLoop.current.run(until: Date())
                if i % 5 == 4 { panel.orderOut(nil) }
            }
        }
    }

    /// The label as it would show, for `--render-menu`.
    func snapshot(_ text: String, _ target: InputMode, hint hintText: String, keepTyping: Bool) -> Data? {
        hint.stringValue = hintText
        hint.isHidden = hintText.isEmpty
        hint.textColor = keepTyping ? .secondaryLabelColor : .tertiaryLabelColor
        badge.stringValue = target == .korean ? "한" : "A"
        word.stringValue = text
        let view = panel.contentView!
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
    #endif

    func hide() {
        generation += 1
        showing = nil
        asked = nil
        panel.orderOut(nil)
    }

    /// Shows the label by `caret`; nil when it is not shown.
    @discardableResult
    private func place(_ text: String, _ target: InputMode, caret: CGRect?) -> NSRect? {
        badge.stringValue = target == .korean ? "한" : "A"
        word.stringValue = text
        panel.setContentSize(panel.contentView!.fittingSize)
        let size = panel.frame.size

        // Accessibility gives top-left coordinates on the primary screen; AppKit counts up
        // from its bottom.
        guard let caret, let primary = NSScreen.screens.first?.frame else {
            hide()
            return nil
        }
        let topLeft = PreviewPlacement.current.frame(of: size, caret: caret)
        var frame = NSRect(x: topLeft.minX, y: primary.height - topLeft.maxY, width: size.width, height: size.height)
        // Kept on the screen the caret is on; nowhere if the caret is on none.
        let caretPoint = NSPoint(x: caret.minX, y: primary.height - caret.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(caretPoint) }) else {
            hide()
            return nil
        }
        let visible = screen.visibleFrame
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        panel.setFrameOrigin(frame.origin)
        panel.orderFrontRegardless()
        return frame
    }
}

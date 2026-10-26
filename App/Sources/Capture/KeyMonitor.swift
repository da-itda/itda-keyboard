import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine
import os

/// The event tap: keeps the word buffer and spots the app's own keys.
///
/// Every event is handed straight back except the two ⌃⌥⌘ shortcuts. Nothing typed is
/// stored beyond the current word, and nothing is written anywhere (spec 13).
@MainActor
final class KeyMonitor {
    /// Marks the events the app posts itself, so the tap does not read them back.
    nonisolated static let injectedMarker: Int64 = 0x4B49_5444

    var onConvert: ((_ triggeredAt: TimeInterval) -> Void)?
    var onReset: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var isPaused = false
    /// The input source the word is being typed in; Backspace means one key only in
    /// English mode.
    var screenMode: () -> InputMode? = { nil }

    private(set) var buffer = WordBuffer()
    private var tap: CFMachPort?
    private var rightCommandDownAt: TimeInterval?
    private var keyPressedWithRightCommand = false
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "capture")

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Fails until Accessibility is granted; the caller retries.
    func start() -> Bool {
        if tap != nil { return true }
        let mask = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyMonitorCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        log.info("event tap started")
        return true
    }

    func resetBuffer() {
        buffer.reset()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            buffer.reset()
            log.notice("event tap re-enabled after \(type.rawValue)")
            return pass
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            buffer.reset()
            return pass
        case .flagsChanged:
            watchRightCommand(event)
            return pass
        case .keyDown:
            break
        default:
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.injectedMarker { return pass }

        let flags = event.flags
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if rightCommandDownAt != nil { keyPressedWithRightCommand = true }

        // ⌃⌥⌘R resets everything, ⌃⌥⌘P pauses (spec 10.1 item 8). Both are swallowed.
        let shortcut: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        if flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]) == shortcut {
            if keyCode == kVK_ANSI_R { onReset?(); return nil }
            if keyCode == kVK_ANSI_P { onTogglePause?(); return nil }
        }

        if isPaused || IsSecureEventInputEnabled() || !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
            || flags.contains(.maskAlphaShift) {
            buffer.reset()
            return pass
        }

        switch USKeyboard.action(keyCode: keyCode, shift: flags.contains(.maskShift)) {
        case .type(let character):
            buffer.type(character)
        case .boundary(let character):
            buffer.boundary(character, at: ProcessInfo.processInfo.systemUptime)
        case .backspace:
            if screenMode() == .english { buffer.backspace() } else { buffer.reset() }
        case .reset:
            buffer.reset()
        }
        return pass
    }

    /// Right ⌘ pressed and released on its own, within half a second, is the manual
    /// conversion key (spec 7, alternative keys).
    private func watchRightCommand(_ event: CGEvent) {
        guard Int(event.getIntegerValueField(.keyboardEventKeycode)) == kVK_RightCommand else {
            keyPressedWithRightCommand = true
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if event.flags.contains(.maskCommand) {
            rightCommandDownAt = now
            keyPressedWithRightCommand = false
        } else if let downAt = rightCommandDownAt {
            rightCommandDownAt = nil
            if !keyPressedWithRightCommand, now - downAt < 0.5, !isPaused {
                // Act after the tap has handed this event back.
                DispatchQueue.main.async { [weak self] in self?.onConvert?(now) }
            }
        }
    }
}

private func keyMonitorCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<KeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    // The tap's run loop source is on the main run loop.
    return MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
}

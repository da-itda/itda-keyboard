import AppKit
import Carbon.HIToolbox
import KeyboardItdaEngine
import os

/// The event tap: classifies each key for the TypingSession, holds keys while a word is
/// being replaced, and spots the switch (right ⌘) and the app's own keys.
///
/// Every event is handed straight back except the two ⌃⌥⌘ shortcuts and, while a word is
/// being replaced, the keys typed meanwhile: those are held and sent on afterwards, so they
/// land after the replacement and in its language. Nothing typed is kept here, and nothing
/// is written anywhere (spec 13).
@MainActor
final class KeyMonitor {
    /// Marks the events the app posts itself, so the tap does not read them back.
    nonisolated static let injectedMarker: Int64 = 0x4B49_5444

    var onConvert: ((_ triggeredAt: TimeInterval) -> Void)?
    /// A key for the session. Return true to hold the keys that follow until
    /// `releaseHeld()`: the word just ended is about to be replaced.
    var onKey: ((TypingSession.Key) -> Bool)?
    /// A shortcut went through (⌘, ⌃ or ⌥ with a key), or keys are not being followed
    /// (paused, a password field). `switchesSource`: it was ⌃Space.
    var onShortcut: ((_ switchesSource: Bool) -> Void)?
    /// A click outside a terminal: the caret may be anywhere.
    var onClick: (() -> Void)?
    var onReset: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var isPaused = false
    /// The frontmost app is one keyboard-itda stays out of (ExcludedApps).
    var isExcluded = false

    private var tap: CFMachPort?
    private var held: [CGEvent] = []
    private var holdingSince: TimeInterval?
    /// Held keys are let go after this long whatever happens (spec 6.2: 200 ms limit).
    private let holdLimit: TimeInterval = 0.3
    private var rightCommandDownAt: TimeInterval?
    private var keyPressedWithRightCommand = false
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "capture")

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Fails until Accessibility is granted; the caller retries.
    func start() -> Bool {
        if tap != nil { return true }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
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

    /// Sends the keys held during a replacement, in the order they were typed. They come
    /// back through the tap as ordinary keys.
    func releaseHeld() {
        holdingSince = nil
        let events = held
        held.removeAll()
        for event in events { event.post(tap: .cghidEventTap) }
    }

    /// Holds the event while a replacement runs; false when not holding.
    private func hold(_ event: CGEvent) -> Bool {
        guard let since = holdingSince else { return false }
        if let copy = event.copy() { held.append(copy) }
        if ProcessInfo.processInfo.systemUptime - since > holdLimit {
            // This key goes out behind the ones held before it, never ahead of them.
            log.notice("held keys released after the time limit")
            releaseHeld()
        }
        return true
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            onShortcut?(false)
            log.notice("event tap re-enabled after \(type.rawValue)")
            return pass
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // ⌘-click (selecting files in Finder) is not the switch.
            if rightCommandDownAt != nil { keyPressedWithRightCommand = true }
            // A click does not move a terminal's cursor (a shell, Claude Code's input), so
            // the word before it is still there for the switch.
            if !ScreenText.frontmostIsTerminal, !isExcluded, !IsSecureEventInputEnabled() { onClick?() }
            return pass
        case .scrollWheel:
            // ⌘-scroll zooms.
            if rightCommandDownAt != nil { keyPressedWithRightCommand = true }
            return pass
        case .flagsChanged:
            watchRightCommand(event)
            return pass
        case .keyDown:
            break
        case .keyUp:
            if event.getIntegerValueField(.eventSourceUserData) == Self.injectedMarker { return pass }
            return hold(event) ? nil : pass
        default:
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.injectedMarker { return pass }
        if hold(event) { return nil }

        let flags = event.flags
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if rightCommandDownAt != nil { keyPressedWithRightCommand = true }

        // ⌃⌥⌘R resets everything, ⌃⌥⌘P pauses (spec 10.1 item 8). Both are swallowed.
        let shortcut: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        if flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]) == shortcut {
            if keyCode == kVK_ANSI_R { onReset?(); return nil }
            if keyCode == kVK_ANSI_P { onTogglePause?(); return nil }
        }

        if isPaused || isExcluded || IsSecureEventInputEnabled() || !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
            || flags.contains(.maskAlphaShift) {
            onShortcut?(keyCode == kVK_Space && flags.contains(.maskControl) && !flags.contains(.maskCommand))
            return pass
        }
        if onKey?(USKeyboard.key(keyCode: keyCode, shift: flags.contains(.maskShift))) == true {
            // The boundary itself goes through; whatever is typed after it waits.
            holdingSince = ProcessInfo.processInfo.systemUptime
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
            if !keyPressedWithRightCommand, now - downAt < 0.5, !isPaused, !isExcluded, !IsSecureEventInputEnabled() {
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

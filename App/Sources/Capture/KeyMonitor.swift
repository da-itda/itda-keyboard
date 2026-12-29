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

    /// What becomes of a key and the keys after it.
    enum KeyOutcome {
        case goesOn
        /// The word is about to be replaced: the keys after this one wait for
        /// `releaseHeld()`.
        case holdsAfter
        /// The same, and this key too, the one that ended the word: it reaches the app
        /// after the replacement, so the app's autocorrect never sees the wrong word.
        case heldWithIt
        /// Taken: the app never sees it (Tab on a completion).
        case swallowed
    }

    var onConvert: ((_ triggeredAt: TimeInterval) -> Void)?
    var onKey: ((TypingSession.Key) -> KeyOutcome)?
    /// A shortcut went through (⌘, ⌃ or ⌥ with a key), or keys are not being followed
    /// (paused, a password field). `switchesSource`: it was ⌃Space.
    var onShortcut: ((_ switchesSource: Bool) -> Void)?
    /// A click outside a terminal: the caret may be anywhere.
    var onClick: (() -> Void)?
    var onReset: (() -> Void)?
    var onTogglePause: (() -> Void)?
    /// A key went by untouched because the frontmost app is one keyboard-itda stays out of:
    /// whether it still is gets checked again (an app that came forward for a moment can be
    /// taken as frontmost after it has gone).
    var onKeyWhileExcluded: (() -> Void)?
    var isPaused = false
    /// The frontmost app is one keyboard-itda stays out of (ExcludedApps).
    var isExcluded = false
    /// The screen is locked: whatever app is reported in front, every key goes by untouched.
    var isLocked = false

    private var tap: CFMachPort?
    private var held = HeldKeys<CGEvent>()
    /// Marks the held keys sent on, so the tap knows them when they come back.
    private nonisolated static let releasedMarker: Int64 = 0x4B49_5445
    /// A held key that ended a word, sent on: the session has had it already.
    private nonisolated static let releasedBoundaryMarker: Int64 = 0x4B49_5446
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
        send(held.release(at: ProcessInfo.processInfo.systemUptime))
    }

    private func send(_ events: [CGEvent]) {
        guard !events.isEmpty else { return }
        for event in events where event.getIntegerValueField(.eventSourceUserData) != Self.releasedBoundaryMarker {
            Self.mark(event, Self.releasedMarker)
        }
        for event in events {
            event.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + HeldKeys<CGEvent>.limit + 0.02) { [weak self] in
            guard let self else { return }
            let step = held.giveUpWaiting(at: ProcessInfo.processInfo.systemUptime)
            if step.lostTrack { log.notice("held keys did not come back in time") }
            send(step.send)
        }
    }

    /// The mark of an event another program posted cannot be changed: setting it does
    /// nothing, and says nothing (macOS 27.3, `itda-typer remark`). With a source of our own
    /// it can.
    private static func mark(_ event: CGEvent, _ marker: Int64) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        guard event.getIntegerValueField(.eventSourceUserData) != marker else { return }
        let flags = event.flags
        event.setSource(CGEventSource(stateID: .privateState))
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: marker)
    }

    /// Holds the event while a replacement runs, or while held keys it overtook are still
    /// on their way back; false when it goes on.
    private func hold(_ event: CGEvent) -> Bool {
        let isReturned = [Self.releasedMarker, Self.releasedBoundaryMarker].contains(event.getIntegerValueField(.eventSourceUserData))
        let step = held.arrives(isReturned: isReturned, at: ProcessInfo.processInfo.systemUptime) { event.copy() }
        if step.lostTrack { log.notice("held keys did not come back in time") }
        send(step.send)
        return step.isHeld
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
            if !ScreenText.frontmostIsTerminal, !isExcluded, !isLocked, !IsSecureEventInputEnabled() { onClick?() }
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
        if event.getIntegerValueField(.eventSourceUserData) == Self.releasedBoundaryMarker { return pass }

        let flags = event.flags
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if rightCommandDownAt != nil { keyPressedWithRightCommand = true }

        // ⌃⌥⌘R resets everything, ⌃⌥⌘P pauses (spec 10.1 item 8). Both are swallowed.
        let shortcut: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        if flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]) == shortcut {
            if keyCode == kVK_ANSI_R { onReset?(); return nil }
            if keyCode == kVK_ANSI_P { onTogglePause?(); return nil }
        }

        // Locked: not even read as a shortcut, so nothing asks the lock screen anything.
        if isLocked { return pass }
        if isExcluded, !isPaused {
            // After the tap has handed the key back.
            DispatchQueue.main.async { [weak self] in self?.onKeyWhileExcluded?() }
        }
        if isPaused || isExcluded || IsSecureEventInputEnabled() || !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
            || flags.contains(.maskAlphaShift) {
            onShortcut?(keyCode == kVK_Space && flags.contains(.maskControl) && !flags.contains(.maskCommand))
            return pass
        }
        // Text another program puts in: the line is no longer what was typed, as after a paste.
        if event.getIntegerValueField(.eventSourceUnixProcessID) != 0,
           let printed = USKeyboard.character(keyCode: keyCode, shift: flags.contains(.maskShift)),
           PostedKey.carriesText(Self.text(of: event), on: printed) {
            onShortcut?(false)
            return pass
        }
        switch onKey?(USKeyboard.key(keyCode: keyCode, shift: flags.contains(.maskShift))) ?? .goesOn {
        case .goesOn:
            return pass
        case .swallowed:
            return nil
        case .holdsAfter:
            held.start(at: ProcessInfo.processInfo.systemUptime)
            return pass
        case .heldWithIt:
            held.start(at: ProcessInfo.processInfo.systemUptime)
            // First of the held keys: keys that overtook a released one wait behind it.
            guard let copy = event.copy() else { return pass }
            Self.mark(copy, Self.releasedBoundaryMarker)
            held.putFirst(copy)
            return nil
        }
    }

    private static func text(of event: CGEvent) -> String {
        var units = [UniChar](repeating: 0, count: 24), length = 0
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        return String(decoding: units.prefix(length), as: UTF16.self)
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
            if !keyPressedWithRightCommand, now - downAt < 0.5, !isPaused, !isExcluded, !isLocked, !IsSecureEventInputEnabled() {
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

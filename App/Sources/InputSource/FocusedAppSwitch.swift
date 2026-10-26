import AppKit
import Carbon

// Selects an input source the way the Input menu does: by asking the app that has keyboard
// focus to switch, through its Text Services Manager port.
//
// TISSelectInputSource from a background app (this one) changes the menu bar, but the
// focused app can keep typing in the old input method: on macOS 27 TextEdit typed 안녕
// after a switch to ABC had been reported done (spec 4.3 risk 1, probe 2026-10-26).
//
// Approach and private symbols from macism by laishulu (MIT License,
// https://github.com/laishulu/macism, TSMUtils.swift); reimplemented here. The symbols are
// resolved at run time, so a macOS that drops them makes this return false and the caller
// falls back to TISSelectInputSource.
enum FocusedAppSwitch {
    private typealias KeyFocusFn = @convention(c) (
        UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<DarwinBoolean>
    ) -> Int32
    private typealias ProcessIDFn = @convention(c) (
        UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>
    ) -> OSStatus
    private typealias RemotePortFn = @convention(c) (CFAllocator?, CFString, pid_t) -> Unmanaged<CFMessagePort>?
    private typealias FlattenFn = @convention(c) (
        TISInputSource, UnsafeMutablePointer<Unmanaged<AnyObject>?>
    ) -> DarwinBoolean

    /// The message the Input menu sends to select a source.
    private static let selectMessageID: Int32 = 7

    static func select(_ source: TISInputSource) -> Bool {
        guard let remotePort = symbol("CFMessagePortCreatePerProcessRemote", RemotePortFn.self),
              let flatten = symbol("_CreateFlattenedInputSource", FlattenFn.self),
              let pid = keyFocusPID()
        else { return false }

        var flattened: Unmanaged<AnyObject>?
        guard flatten(source, &flattened).boolValue, let flat = flattened?.takeRetainedValue() else { return false }
        let request = ["tsmInputSourceSelectedInpSrcKey": flat] as CFDictionary
        guard let data = CFPropertyListCreateData(nil, request, .xmlFormat_v1_0, 0, nil)?.takeRetainedValue(),
              let port = remotePort(nil, "com.apple.tsm.portname" as CFString, pid)?.takeRetainedValue()
        else { return false }

        // Synchronous, so the keys and text that follow reach the new input method; bounded
        // in case the app hangs.
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(
            port, selectMessageID, data, 0.3, 0.3, CFRunLoopMode.defaultMode.rawValue, &reply)
        guard status == kCFMessagePortSuccess else { return false }
        if let replyData = reply?.takeRetainedValue(),
           let answer = CFPropertyListCreateWithData(nil, replyData, 0, nil, nil)?.takeRetainedValue()
               as? [String: Any],
           let error = answer["tsmInputModeReplyToServerErrorKey"] as? Int, error != 0 {
            return false
        }
        return true
    }

    /// The process receiving key events; not always the frontmost app (a non-activating
    /// panel can hold keyboard focus).
    static func keyFocusPID() -> pid_t? {
        guard let keyFocus = symbol("CPSGetKeyFocusProcess", KeyFocusFn.self),
              let processID = symbol("GetProcessPID", ProcessIDFn.self)
        else { return nil }
        _ = NSApplication.shared  // CPSGetKeyFocusProcess needs a window server connection.
        var psn = ProcessSerialNumber()
        var ignored: DarwinBoolean = false
        var pid: pid_t = -1
        guard keyFocus(&psn, &ignored) == 0, processID(&psn, &pid) == noErr, pid > 0 else { return nil }
        return pid
    }

    private static func symbol<T>(_ name: String, _: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
    }
}

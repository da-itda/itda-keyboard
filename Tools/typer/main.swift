import AppKit
import ApplicationServices
import Carbon
// itda-typer <script> <out>: a test helper that types real keys. Script lines:
//   activate <bundle id> | source <input source id> | keys <text>[\t<ms>] | sleep <ms>
//   read  (appends the focused field's value and selection to <out>)
//   marker <rounds>  (does a mark on a posted event survive to the session's taps? Posts only
//            the release of F13–F20, which types nothing)
//   remark <seconds> / postup <mark>  (run by two copies: does a mark put on another program's
//            event stick when the event is sent on?)
//   axapps  (per running app: how long it takes to name its focused element, and whether an
//            assistive app has switched its accessibility on; no text is read)
//   axtime <seconds>  (the same question to the app in front, four times a second)
// Specials in keys: ⌘x command+x, ⏎ Return, ⎋ Escape, ⌫ Backspace.
let args = CommandLine.arguments
// Up here: a script's globals are set in order, and the commands run before the end is reached.
nonisolated(unsafe) var remarkSeen: [String: [String]] = [:]
nonisolated(unsafe) var markerSeen: [String] = []
nonisolated(unsafe) var markerSent: UInt64 = 0
let out = URL(fileURLWithPath: args[2])
func write(_ s: String) {
    let h = (try? FileHandle(forWritingTo: out)) ?? { FileManager.default.createFile(atPath: out.path, contents: nil); return try! FileHandle(forWritingTo: out) }()
    h.seekToEndOfFile(); h.write((s + "\n").data(using: .utf8)!); h.closeFile()
}
write("trusted=\(AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary))")
guard AXIsProcessTrusted() else { exit(1) }
var codes: [Character: (CGKeyCode, Bool)] = [:]
let base: [Character: CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"9":25,"7":26,"8":28,"0":29,"o":31,"u":32,"i":34,"p":35,"l":37,"j":38,"k":40,"n":45,"m":46," ":49,".":47,"/":44,"-":27,";":41,"=":24,",":43]
for (c, k) in base { codes[c] = (k, false); if c.isLetter { codes[Character(c.uppercased())] = (k, true) } }
codes[":"] = (41, true); codes["?"] = (44, true); codes["_"] = (27, true)
let src = CGEventSource(stateID: .hidSystemState)
func post(_ k: CGKeyCode, _ f: CGEventFlags) {
    let d = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: true)!; d.flags = f; d.post(tap: .cghidEventTap)
    let u = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false)!; u.flags = f; u.post(tap: .cghidEventTap)
}
func keys(_ text: String, _ ms: Int) {
    var cmd = false
    for ch in text {
        if ch == "⌘" { cmd = true; continue }
        let special: [Character: CGKeyCode] = ["⏎": 36, "⎋": 53, "⌫": 51, "⌦": 117]
        if let k = special[ch] { post(k, []); usleep(UInt32(ms * 1000)); continue }
        guard let (k, shift) = codes[ch] else { continue }
        var f: CGEventFlags = []
        if shift { f.insert(.maskShift) }
        if cmd { f.insert(.maskCommand); cmd = false }
        post(k, f); usleep(UInt32(ms * 1000))
    }
}
func focusedValue() -> String {
    let sys = AXUIElementCreateSystemWide()
    var app: CFTypeRef?; AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &app)
    guard let app else { return "<no app>" }
    var el: CFTypeRef?; AXUIElementCopyAttributeValue(app as! AXUIElement, kAXFocusedUIElementAttribute as CFString, &el)
    guard let el else { return "<no element>" }
    var v: CFTypeRef?; AXUIElementCopyAttributeValue(el as! AXUIElement, kAXValueAttribute as CFString, &v)
    var sel: CFTypeRef?; AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSelectedTextAttribute as CFString, &sel)
    return "value=[\(v as? String ?? "?")] selected=[\(sel as? String ?? "?")]"
}
for line in (try! String(contentsOfFile: args[1], encoding: .utf8)).split(separator: "\n") {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    guard let cmd = parts.first else { continue }
    let rest = parts.count > 1 ? parts[1] : ""
    switch cmd {
    case "activate":
        NSRunningApplication.runningApplications(withBundleIdentifier: rest).first?.activate()
        usleep(600_000)
    case "source":  // as keyboard-itda does: through the focused app, then TIS
        let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: rest] as CFDictionary, false).takeRetainedValue() as! [TISInputSource]
        if let s = list.first { _ = FocusedAppSwitch.select(s); TISSelectInputSource(s) }
        usleep(300_000)
    case "keys":
        let p = rest.split(separator: "\t").map(String.init)
        keys(p[0], p.count > 1 ? Int(p[1])! : 70)
    case "src":  // select without waiting
        let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: rest] as CFDictionary, false).takeRetainedValue() as! [TISInputSource]
        if let s = list.first { TISSelectInputSource(s) }
    case "pause":  // ⌃⌥⌘P, keyboard-itda's pause toggle
        post(35, [.maskControl, .maskAlternate, .maskCommand]); usleep(300_000)
    case "sleep": usleep(UInt32(Int(rest)! * 1000))
    case "read": write("\(rest)\t\(focusedValue())")
    case "dump":
        let sys = AXUIElementCreateSystemWide()
        var app: CFTypeRef?; AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &app)
        var el: CFTypeRef?; AXUIElementCopyAttributeValue(app as! AXUIElement, kAXFocusedUIElementAttribute as CFString, &el)
        var cur = el as! AXUIElement
        for _ in 0..<25 {
            func a(_ n: String) -> String { var v: CFTypeRef?; AXUIElementCopyAttributeValue(cur, n as CFString, &v); return v.map { "\($0)" } ?? "-" }
            write("\(a("AXRole")) | \(a("AXSubrole")) | url=\(a("AXURL")) | title=\(a("AXTitle")) | desc=\(a("AXDescription")) | id=\(a("AXIdentifier")) | dom=\(a("AXDOMIdentifier")) | cls=\(a("AXDOMClassList"))".replacingOccurrences(of: "\n", with: " "))
            var p: CFTypeRef?; AXUIElementCopyAttributeValue(cur, "AXParent" as CFString, &p)
            guard let p, CFGetTypeID(p) == AXUIElementGetTypeID() else { break }
            cur = p as! AXUIElement
        }
    case "marker":  // see markerProbe
        markerProbe(rounds: Int(rest) ?? 5)
    case "remark": remarkProbe(seconds: Double(rest) ?? 4)
    case "postup":  // the release of F13, F14 and F15 with this mark
        for key in [105, 107, 113] as [CGKeyCode] {
            let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: key, keyDown: false)!
            event.setIntegerValueField(.eventSourceUserData, value: Int64(rest) ?? 0)
            event.post(tap: .cghidEventTap); usleep(200_000)
        }
    case "axapps":
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
            let el = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(el, 1)
            func flag(_ n: String) -> String { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, n as CFString, &v) == .success ? "\(v!)" : "-" }
            let (ms, error) = askFocused(el)
            write("\(app.bundleIdentifier ?? "?")\t\(String(format: "%.1f", ms))ms\terr=\(error)\tenhanced=\(flag("AXEnhancedUserInterface"))\tmanual=\(flag("AXManualAccessibility"))")
        }
    case "axtime":
        let until = Date() + Double(rest)!
        while Date() < until {
            let started = DispatchTime.now().uptimeNanoseconds
            let sys = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(sys, 1)
            var app: CFTypeRef?; let e = AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &app)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
            var pid: pid_t = 0
            if e == .success { AXUIElementGetPid(app as! AXUIElement, &pid) }
            let name = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
            var asked = (0.0, Int32(-1))
            if pid != 0 { let el = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(el, 1); asked = askFocused(el) }
            write("\(Int(Date().timeIntervalSince1970))\t\(name)\tsystem \(String(format: "%.1f", ms))\tfocused \(String(format: "%.1f", asked.0))\terr=\(e.rawValue)/\(asked.1)")
            usleep(250_000)
        }
    default: break
    }
}
/// keyboard-itda knows the keys it sends on by a mark in eventSourceUserData. Something else
/// on the Mac that rebuilds events loses it (Skydive, 2026-12-29).
func markerProbe(rounds: Int) {
    let callback: CGEventTapCallBack = { _, _, event, info in
        if [777, 0x4B49_5445].contains(event.getIntegerValueField(.eventSourceUserData)) {
            markerSeen.append("\(info == nil ? "head" : "tail") key=\(event.getIntegerValueField(.keyboardEventKeycode)) mark=\(event.getIntegerValueField(.eventSourceUserData)) pid=\(event.getIntegerValueField(.eventSourceUnixProcessID)) state=\(event.getIntegerValueField(.eventSourceStateID)) +\(String(format: "%.1f", Double(event.timestamp - markerSent) / 1e6))ms")
        }
        return Unmanaged.passUnretained(event)
    }
    for (place, info) in [(CGEventTapPlacement.headInsertEventTap, nil), (.tailAppendEventTap, UnsafeMutableRawPointer(bitPattern: 1))] {
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: place, options: .listenOnly,
                                          eventsOfInterest: 1 << CGEventType.keyUp.rawValue, callback: callback, userInfo: info)
        else { write("no tap"); return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }
    write("my pid=\(getpid())")
    for round in 0..<rounds {
        for (name, to) in [("hid", CGEventTapLocation.cghidEventTap), ("session", .cgSessionEventTap)] {
            markerSeen = []
            let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: [90, 79, 80, 105, 107][round % 5], keyDown: false)!
            event.setIntegerValueField(.eventSourceUserData, value: round < 5 ? 777 : 0x4B49_5445)
            markerSent = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - 1_000_000
            event.post(tap: to)
            RunLoop.main.run(until: Date() + 0.25)
            write("\(round) \(name)\t\(markerSeen.isEmpty ? "did not come" : markerSeen.joined(separator: " | "))")
        }
    }
}
/// Sends on, once, a copy of another program's event as keyboard-itda does with held keys,
/// marked anew in one of a few ways, and writes what comes back.
func remarkProbe(seconds: Double) {
    let callback: CGEventTapCallBack = { _, _, event, _ in
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        // F13 as it is, F14 a new source, F15 rebuilt from the key alone.
        guard let how = [105: "as is", 107: "new source", 113: "rebuilt"][key] else { return Unmanaged.passUnretained(event) }
        let line = "mark=\(event.getIntegerValueField(.eventSourceUserData)) pid=\(event.getIntegerValueField(.eventSourceUnixProcessID))"
        let first = remarkSeen[how] == nil
        remarkSeen[how, default: []].append(line)
        guard first, var copy = event.copy() else { return Unmanaged.passUnretained(event) }
        if how == "new source" { copy.setSource(CGEventSource(stateID: .privateState)) }
        if how == "rebuilt" {
            copy = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: CGKeyCode(key), keyDown: false)!
            copy.flags = event.flags
        }
        copy.setIntegerValueField(.eventSourceUserData, value: 888)
        remarkSeen[how]!.append("set to \(copy.getIntegerValueField(.eventSourceUserData))")
        copy.post(tap: .cghidEventTap)
        return Unmanaged.passUnretained(event)
    }
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                      eventsOfInterest: 1 << CGEventType.keyUp.rawValue, callback: callback, userInfo: nil)
    else { write("no tap"); return }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    RunLoop.main.run(until: Date() + seconds)
    for (how, seen) in remarkSeen { write("\(how)\t\(seen.joined(separator: " → "))") }
}
func askFocused(_ app: AXUIElement) -> (Double, Int32) {
    let started = DispatchTime.now().uptimeNanoseconds
    var v: CFTypeRef?; let e = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &v)
    return (Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6, e.rawValue)
}
write("done")
exit(0)

// Copied from App/Sources/InputSource/FocusedAppSwitch.swift (macism approach, MIT).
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

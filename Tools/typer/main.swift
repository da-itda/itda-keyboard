import AppKit
import ApplicationServices
import Carbon
// itda-typer <script> <out>: a test helper that types real keys. Script lines:
//   activate <bundle id> | source <input source id> | keys <text>[\t<ms>] | sleep <ms>
//   read  (appends the focused field's value and selection to <out>)
// Specials in keys: ⌘x command+x, ⏎ Return, ⎋ Escape, ⌫ Backspace.
let args = CommandLine.arguments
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
    default: break
    }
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

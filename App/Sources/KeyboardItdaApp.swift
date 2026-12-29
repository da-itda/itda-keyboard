import AppKit
import KeyboardItdaEngine
import SwiftUI

@main
enum Entry {
    static func main() {
        #if DEBUG
        // `keyboard-itda --probe` from a terminal runs the replacement on TextEdit under the
        // terminal's own permissions (Tools/probe). Debug builds only.
        if CommandLine.arguments.contains("--probe-close-terminal") { return Probe.closeTerminalWindows() }
        if CommandLine.arguments.contains("--probe") { return Probe.run() }
        if CommandLine.arguments.contains("--probe-switch") { return SwitchProbe.run() }
        if CommandLine.arguments.contains("--probe-inject") { return InjectProbe.run() }
        if CommandLine.arguments.contains("--probe-commit") { return CommitProbe.run() }
        if CommandLine.arguments.contains("--probe-programs") {
            var decider = try! LanguagePack.load()
            let names = ProgramNames.scan()
            let taken = decider.fix(names)
            print("읽은 이름 \(names.count)개, 고정 \(taken.count)개")
            print("고정:", taken.sorted().joined(separator: " "))
            print("뺌(흔한 한국어로 읽힘):", names.subtracting(taken).filter { $0.count >= 3 }.sorted().joined(separator: " "))
            return
        }
        if CommandLine.arguments.contains("--check-daily") {
            // keyboard-itda --check-daily: the daily review with files, in a folder of its own.
            MainActor.assumeIsolated { DailyLearning.check() }
            return
        }
        if CommandLine.arguments.contains("--render-menu") {
            // keyboard-itda --render-menu <folder>: the menu panel as PNGs, one per state.
            let folder = URL(fileURLWithPath: CommandLine.arguments.last!)
            MainActor.assumeIsolated {
                for state in ["normal", "paused", "permission", "off-here", "fresh"] {
                    for dark in [false, true] {
                        AppModel.shared.showcase(state)
                        let host = NSHostingView(rootView: MenuPanel(model: AppModel.shared)
                            .background(Color(nsColor: .windowBackgroundColor)))
                        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                        host.frame = CGRect(origin: .zero, size: host.fittingSize)
                        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                        window.contentView = host
                        host.layoutSubtreeIfNeeded()
                        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                        host.cacheDisplay(in: host.bounds, to: rep)
                        guard let png = rep.representation(using: .png, properties: [:]) else { continue }
                        try? png.write(to: folder.appendingPathComponent("menu-\(state)\(dark ? "-dark" : "").png"))
                    }
                }
                let label = PreviewPanel()
                for (name, text, target, hint, keep) in [("keep-typing", "안녕하세요", KeyboardItdaEngine.InputMode.korean, "그대로 치세요", true),
                                                         ("keep-typing-en", "github", .english, "그대로 치세요", true),
                                                         ("unsure", "안녕", .korean, "⌘", false)] {
                    try? label.snapshot(text, target, hint: hint, keepTyping: keep)?
                        .write(to: folder.appendingPathComponent("label-\(name).png"))
                }
                AppModel.shared.showcase("normal")
                SettingsWindow.render(model: AppModel.shared, to: folder)
                for step in 0..<4 {
                    AppModel.shared.showcase(step == 2 ? "permission" : "normal")
                    let host = NSHostingView(rootView: OnboardingView(model: AppModel.shared, finish: {}, step: step)
                        .background(Color(nsColor: .windowBackgroundColor)))
                    host.frame = CGRect(origin: .zero, size: host.fittingSize)
                    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("onboarding-\(step + 1).png"))
                }
            }
            return
        }
        if CommandLine.arguments.contains("--probe-source-once") {
            // Switches the source once by the app's port, then by the system, reading back
            // each time, and puts it back. No key is typed.
            MainActor.assumeIsolated {
                let sources = InputSources()
                @MainActor func now() -> String { InputSources.currentID()?.split(separator: ".").last.map(String.init) ?? "?" }
                let start = sources.currentMode ?? .english
                let other: KeyboardItdaEngine.InputMode = start == .korean ? .english : .korean
                print("키 받는 앱 pid \(FocusedAppSwitch.keyFocusPID() ?? -1) (\(ScreenText.keyAppID ?? "?")), 처음 \(now())")
                let viaApp = sources.select(other)
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                print("앱에 요청: 답 \(viaApp), 시스템 \(now())")
                sources.select(start)
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                let viaTIS = sources.select(other, viaFocusedApp: false)
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                print("시스템에 요청: 답 \(viaTIS), 시스템 \(now())")
                sources.select(start)
                sources.select(start, viaFocusedApp: false)
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                print("되돌림: \(now())")
            }
            return
        }
        if CommandLine.arguments.contains("--probe-label-cost") {
            // keyboard-itda --probe-label-cost [n] [pool]: the label's caret lookup n times on a
            // queue like the label's, reading only (no key is typed); memory before and after.
            let args = CommandLine.arguments
            let n = args.firstIndex(of: "--probe-label-cost").flatMap { args.count > $0 + 1 ? Int(args[$0 + 1]) : nil } ?? 300
            let pool = args.contains("pool")
            func footprint() -> Double {
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
                _ = withUnsafeMutablePointer(to: &info) {
                    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
                }
                return Double(info.phys_footprint) / 1_048_576
            }
            if args.contains("panel") {
                MainActor.assumeIsolated {
                    let label = PreviewPanel()
                    let caret = CGRect(x: 300, y: 300, width: 0, height: 16)
                    label.stress(50, caret: caret)  // the first shows set things up
                    let start = footprint(), began = Date()
                    label.stress(n, caret: caret)
                    let mid = footprint()
                    RunLoop.current.run(until: Date().addingTimeInterval(3))
                    let rested = footprint()
                    malloc_zone_pressure_relief(nil, 0)
                    print(String(format: "말풍선 %d번: %.2fms/번, 메모리 %.1f → %.1f MB (3초 뒤 %.1f, 정리 뒤 %.1f)",
                                 n, (Date().timeIntervalSince(began) - 3) * 1000 / Double(n), start, mid, rested, footprint()))
                }
                return
            }
            let terminal = ScreenText.frontmostIsTerminal
            let queue = pool ? DispatchQueue(label: "cost", autoreleaseFrequency: .workItem) : DispatchQueue(label: "cost")
            let start = footprint(), began = Date()
            let group = DispatchGroup()
            for _ in 0..<n {
                queue.async(group: group) {
                    _ = terminal ? ScreenText.terminalCaret(before: "키보드잇다 말풍선 시험 xq", pendingColumns: 0)
                        : ScreenText.caretLookup().caret
                }
            }
            group.wait()
            let mid = footprint()
            Thread.sleep(forTimeInterval: 2)
            print(String(format: "%@ %@ %d번: %.1fms/번, 메모리 %.1f → %.1f MB (2초 뒤 %.1f)",
                         ScreenText.keyAppID ?? "?", terminal ? "터미널" : "글칸", n,
                         Date().timeIntervalSince(began - 2) * 1000 / Double(n) - 2000 / Double(n), start, mid, footprint()))
            return
        }
        if CommandLine.arguments.contains("--probe-caret") {
            let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
            print("\(app) caret \(ScreenText.caretRect().map { "\($0)" } ?? "없음") window \(ScreenText.focusedWindowFrame().map { "\($0)" } ?? "없음")")
            return
        }
        #endif
        KeyboardItdaApp.main()
    }
}

struct KeyboardItdaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = AppModel.shared

    /// The menu bar icon and its panel are AppKit's (StatusItemController), sized to 22 pt;
    /// SwiftUI only needs some scene to run the app. One that is never shown: an empty
    /// Settings scene came back as a blank 900×450 window whenever the app was relaunched.
    var body: some Scene {
        MenuBarExtra("키보드잇다", isInserted: .constant(false)) { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// SIGTERM (pkill, logout, an installer replacing the app) ends the app without
    /// applicationWillTerminate; caught here so the input source and the person's own 한/A
    /// setting are put back all the same. SIGKILL cannot be caught.
    private var termination: DispatchSourceSignal?
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard LaunchCheck.isInPlace() else { return NSApp.terminate(nil) }
        LaunchCheck.quitOtherCopies()
        started = true
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
            AppModel.shared.neighbors.flush()
            AppModel.shared.stop()
        }
            exit(0)
        }
        source.resume()
        termination = source
        MainActor.assumeIsolated {
            StatusItemController.install(model: AppModel.shared)
            AppModel.shared.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard started else { return }
        MainActor.assumeIsolated { AppModel.shared.stop() }
    }
}

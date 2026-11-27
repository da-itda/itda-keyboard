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
                SettingsWindow.renderTabs(model: AppModel.shared, to: folder)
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { AppModel.shared.stop() }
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
        MainActor.assumeIsolated { AppModel.shared.stop() }
    }
}

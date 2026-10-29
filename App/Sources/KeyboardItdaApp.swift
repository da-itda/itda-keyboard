import AppKit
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

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.isPaused ? "keyboard.badge.ellipsis" : "keyboard")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.stop() }
    }
}

private struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(status)
        if model.devTypingLog { Text("● 개발용 입력 기록 중 — 끄려면 아래 항목 해제") }
        Text("입력 소스: \(model.sourceName)")
        if model.inExcludedApp { Text("지금 앱에서는 꺼짐 (원격 데스크톱·가상 머신)") }
        if let record = model.lastRecord {
            Text("마지막: \(record.kind) \(record.result.rawValue) · \(record.direction) · \(String(format: "%.0f", record.replaceMs))ms")
            Text("화면 확인: 변환 전 \(record.screenCheck.rawValue) · 변환 후 \(record.resultCheck.rawValue)")
        }
        Text(model.packLoaded ? "자동 변환: 단어를 치고 띄어쓰면 판정" : "언어 데이터 불러오는 중…")
        Text("스위치: 오른쪽 ⌘ — 놓친 단어 고치기·직전 자동 변환 되돌리기 (학습함)")

        Divider()
        if model.needsRelaunch {
            Button("권한이 반영되지 않았습니다 — keyboard-itda 다시 시작") { model.relaunch() }
        }
        if !model.accessibility {
            Button("손쉬운 사용 권한 열기…") { Permissions.openAccessibilitySettings() }
        }
        if !model.inputMonitoring {
            Button("입력 모니터링 권한 열기…") { Permissions.openInputMonitoringSettings() }
        }
        Toggle("자동 변환", isOn: $model.automatic)
        Toggle("확실하면 치는 중에 바로 바꾸기", isOn: $model.switchWhileTyping)
            .disabled(!model.automatic)
        Toggle("처음 2~4키로 언어를 알아채 바꾸기", isOn: $model.earlySwitch)
            .disabled(!model.automatic || !model.switchWhileTyping)
        Picker("치는 중 말풍선", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
            ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Toggle("되돌아가면 다른 언어로 읽어 보여 주기", isOn: $model.showsCheck)
        Toggle("macOS 입력 소스 표시 (커서 옆 한/A)", isOn: $model.showsSystemIndicator)
        Toggle(model.devTypingLog ? "개발용 입력 기록 중 (모든 입력 저장)" : "개발용 입력 기록 (모든 입력 저장)",
               isOn: $model.devTypingLog)
        Button("설정…") { SettingsWindow.open(model: model) }
        Toggle("일시정지 (⌃⌥⌘P)", isOn: Binding(get: { model.isPaused }, set: { _ in model.togglePause() }))
        Toggle("바꾸기 전에 화면 글자 확인", isOn: $model.checkScreen)
        Picker("입력 소스 전환 방식", selection: $model.switchMethod) {
            ForEach(SwitchMethod.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Button("상태 초기화 (⌃⌥⌘R)") { model.resetAll() }
        Button("학습한 단어 \(model.learnedCount)개 지우기") { model.forgetLearnedWords() }
            .disabled(model.learnedCount == 0)
        Button("변환 기록 폴더 열기") {
            try? FileManager.default.createDirectory(at: ConversionLog.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(ConversionLog.folder)
        }

        Divider()
        Button("keyboard-itda 종료") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String {
        if !model.accessibility || !model.inputMonitoring || !model.tapRunning {
            return "권한 필요: 손쉬운 사용 \(mark(model.accessibility)) · 입력 모니터링 \(mark(model.inputMonitoring))"
        }
        return model.isPaused ? "일시정지됨" : "동작 중"
    }

    private func mark(_ granted: Bool) -> String { granted ? "✓" : "✗" }
}

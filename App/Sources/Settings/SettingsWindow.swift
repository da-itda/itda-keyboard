import AppKit
import SwiftUI
import ServiceManagement

/// The settings window: one plain page in the macOS look (as Fast Search Itda's), with only
/// what a person decides for themselves (user, 2026-12-23). What was tuning for development
/// (switch method, screen check, macOS's 한/A label, the program-name list, placement of the
/// label) keeps its stored value and its default, without a control. A plain window rather
/// than a SwiftUI Settings scene: a menu bar app has no app menu to reach one, and it must
/// come to the front over the app in use. Held ⌥ while opening shows the development log.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?
    private static let state = SettingsState()

    static func open(model: AppModel, words: Bool = false) {
        StatusItemController.shared?.close()
        #if DEVLOG
        state.showsDevelopment = NSEvent.modifierFlags.contains(.option) || state.showsDevelopment
        #endif
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model, state: state))
            host.sizingOptions = [.preferredContentSize]
            // A window made from a view controller follows the controller's title, which was
            // nil and showed 무제 (user, 2026-12-23); so both carry it.
            host.title = "키보드잇다 설정"
            let window = NSWindow(contentViewController: host)
            window.title = "키보드잇다 설정"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        if words { state.showsWords = true }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class SettingsState: ObservableObject {
    @Published var showsWords = false
    @Published var showsDevelopment = false
}

#if DEBUG
extension SettingsWindow {
    /// The page and the word list as PNGs, light and dark, for `--render-menu`.
    static func render(model: AppModel, to folder: URL) {
        let views: [(String, AnyView)] = [
            ("settings", AnyView(SettingsView(model: model, state: SettingsState()))),
            ("settings-words", AnyView(LearnedWordsView(model: model, close: {}))),
        ]
        for (name, view) in views {
            for dark in [false, true] {
                let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = CGRect(origin: .zero, size: host.fittingSize)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
            }
        }
    }
}
#endif

/// Every row one shape, as macOS's own settings: a title with a grey line under it on the
/// left, its switch, menu or button on the right, so everything lines up (user, 2026-12-23:
/// checkboxes, indents and buttons floating at the right did not).
private struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: SettingsState

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.automatic) {
                    Text("자동 변환")
                    Text("띄어쓰기에서 한/영을 잘못 놓고 친 단어 바로잡기")
                }
                Toggle(isOn: Binding(get: { model.switchesWhileTyping }, set: { model.switchesWhileTyping = $0 })) {
                    Text("치는 중에 바로 바꾸기")
                    Text("처음 몇 키로 알아채 띄어쓰기 전에 바꿈")
                }
                .disabled(!model.automatic)
                Picker(selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                    ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.shortLabel).tag($0) }
                } label: {
                    Text("말풍선")
                    Text("치는 단어를 다른 언어로 읽어 커서 옆에 보여 주기")
                }
                .pickerStyle(.menu)
                Toggle(isOn: $model.showsCheck) {
                    Text("되돌아가 확인")
                    Text("커서를 단어 뒤로 옮기면 다른 언어로 읽어 보여 주기")
                }
            } header: {
                Text("변환")
            }

            Section("자동완성") {
                Toggle(isOn: $model.completesWords) {
                    Text("Tab으로 한글 단어 끝내기")
                    Text("끝낼 단어가 확실하면 말풍선에 띄우고 Tab으로 마저 침")
                }
                Toggle(isOn: $model.completionLearns) {
                    Text("내가 친 단어로 더 잘 맞히기")
                    Text("친 한글 단어를 이 Mac에만 저장 (\(model.myWordCount)개)")
                }
                .disabled(!model.completesWords)
                LabeledContent {
                    Button("지우기") { model.clearMyWords() }
                        .disabled(model.myWordCount == 0)
                } label: {
                    Text("내 단어")
                    Text("저장한 단어를 모두 지움")
                }
            }

            Section("학습") {
                LabeledContent {
                    Button("목록 보기…") { state.showsWords = true }
                } label: {
                    Text("학습한 단어 \(model.learnedList.count)개")
                    Text("오른쪽 ⌘로 고친 단어를 기억해 다음부터 알아서 바꿈")
                }
            }

            if !model.disabledApps.isEmpty {
                Section("꺼 둔 앱") {
                    ForEach(model.disabledApps.sorted(), id: \.self) { id in
                        LabeledContent(AppName.of(id)) {
                            Button("다시 켜기") { model.setDisabled(id, false) }
                        }
                    }
                }
            }

            Section {
                Toggle(isOn: $model.launchAtLogin) {
                    Text("로그인 시 열기")
                    Text(model.launchAtLoginNeedsApproval ? "시스템 설정 › 일반 › 로그인 항목에서 꺼져 있음"
                                                          : "Mac을 켜면 메뉴 막대에 바로 켜짐")
                }
                if model.launchAtLoginNeedsApproval {
                    LabeledContent("로그인 항목") {
                        Button("열기…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                LabeledContent {
                    Button("다시 보기") { OnboardingWindow.open(model: model) }
                } label: {
                    Text("처음 안내")
                    Text("입력 소스·권한 확인과 사용법")
                }
            } header: {
                Text("일반")
            } footer: {
                Text("버전 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-") (빌드 \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-")) · 일시정지 ⌃⌥⌘P")
                    .font(.caption).foregroundStyle(.secondary)
            }

            #if DEVLOG
            if state.showsDevelopment {
                Section("개발용") {
                    Toggle(isOn: $model.devTypingLog) {
                        Text("입력 기록")
                        Text("치는 단어와 판정·변환 결과를 이 Mac에 저장")
                    }
                    LabeledContent("기록 파일") {
                        HStack {
                            Button("폴더 열기") {
                                try? FileManager.default.createDirectory(at: ConversionLog.folder, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(ConversionLog.folder)
                            }
                            Button("지우기") { DevTypingLog.delete() }
                        }
                    }
                }
            }
            #endif
        }
        .formStyle(.grouped)
        // Everything shows at 800; on a smaller screen the window fits it and the page scrolls.
        .frame(width: 500, height: min(800, (NSScreen.main?.visibleFrame.height ?? 900) - 80))
        .onAppear { model.refreshLaunchAtLogin() }
        .sheet(isPresented: $state.showsWords) {
            LearnedWordsView(model: model, close: { state.showsWords = false })
        }
    }
}

/// The learned words as a sheet: how each reads, searchable, each one forgettable.
private struct LearnedWordsView: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var search = ""

    private var shown: [LearnedEntry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.learnedList }
        return model.learnedList.filter { $0.reading.contains(query) || $0.other.contains(query) || $0.keys.contains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("학습한 단어 \(model.learnedList.count)개").font(.headline)
            Text("고친 단어는 바로 적용되고, 하루에 한 번 실수를 걸러 오래 기억합니다. 잘못 기억한 단어는 지우면 됩니다.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("찾기", text: $search).textFieldStyle(.roundedBorder)
            List {
                ForEach(shown) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.reading)
                            Text("\(entry.other) 아님").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.newlyLearned.contains(entry.keys) {
                            Text("새 단어").font(.caption).foregroundStyle(.secondary)
                        }
                        Button("지우기") { model.forget(entry.keys) }
                    }
                }
            }
            .listStyle(.inset)
            .frame(height: 280)
            .overlay {
                if shown.isEmpty {
                    Text(model.learnedList.isEmpty ? "오른쪽 ⌘로 고친 단어가 여기 쌓입니다." : "찾는 단어가 없습니다.")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("모두 지우기…") { confirmForgetAll() }
                    .disabled(model.learnedList.isEmpty)
                Spacer()
                Button("완료", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func confirmForgetAll() {
        let alert = NSAlert()
        alert.messageText = "학습한 단어를 모두 지울까요?"
        alert.informativeText = "\(model.learnedList.count)개를 지웁니다. 되돌릴 수 없습니다."
        alert.addButton(withTitle: "모두 지우기")
        alert.addButton(withTitle: "취소")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { model.forgetLearnedWords() }
    }
}

/// An app's name from its bundle identifier, or the identifier when it is not installed.
enum AppName {
    static func of(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

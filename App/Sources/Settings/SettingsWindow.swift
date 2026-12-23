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
        state.showsDevelopment = NSEvent.modifierFlags.contains(.option) || state.showsDevelopment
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

private struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: SettingsState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            conversion
            Divider().padding(.vertical, 16)
            words
            if !model.disabledApps.isEmpty {
                Divider().padding(.vertical, 16)
                disabledApps
            }
            if state.showsDevelopment {
                Divider().padding(.vertical, 16)
                development
            }
            Divider().padding(.vertical, 16)
            footer
        }
        .toggleStyle(.checkbox)
        .padding(22)
        .frame(width: 460, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.refreshLaunchAtLogin() }
        .sheet(isPresented: $state.showsWords) {
            LearnedWordsView(model: model, close: { state.showsWords = false })
        }
    }

    private var conversion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("변환").font(.headline)
            Text("한/영을 잘못 놓고 친 단어를 알아서 바로잡습니다. 놓친 단어는 오른쪽 ⌘로 고칩니다.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
            Toggle("띄어쓰기에서 잘못 친 단어 바로잡기", isOn: $model.automatic)
            Toggle("치는 중에 바로 바꾸기",
                   isOn: Binding(get: { model.switchesWhileTyping }, set: { model.switchesWhileTyping = $0 }))
                .disabled(!model.automatic)
                .padding(.leading, 20)
            Picker("말풍선", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.shortLabel).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Toggle("한글 단어를 Tab으로 끝내기 (자동완성)", isOn: $model.completesWords)
            // Words typed, kept on this Mac: the person's to keep or delete.
            HStack {
                Toggle("내가 친 단어로 더 잘 맞히기", isOn: $model.completionLearns)
                    .disabled(!model.completesWords)
                Spacer()
                Button("내 단어 지우기") { model.clearMyWords() }
                    .disabled(model.myWordCount == 0)
            }
            .padding(.leading, 20)
            Toggle("커서를 단어 뒤로 옮기면 다른 언어로 읽어 보여 주기", isOn: $model.showsCheck)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("학습한 단어").font(.headline)
            HStack {
                Text("오른쪽 ⌘로 고친 단어 \(model.learnedList.count)개를 기억해 다음부터 알아서 바꿉니다.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("목록 보기…") { state.showsWords = true }
            }
        }
    }

    private var disabledApps: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("꺼 둔 앱").font(.headline)
            ForEach(model.disabledApps.sorted(), id: \.self) { id in
                HStack {
                    Text(AppName.of(id))
                    Spacer()
                    Button("다시 켜기") { model.setDisabled(id, false) }
                }
            }
        }
    }

    private var development: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("개발용").font(.headline)
            Toggle("치는 단어와 판정·변환 결과를 이 Mac에 저장", isOn: $model.devTypingLog)
            HStack {
                Button("폴더 열기") {
                    try? FileManager.default.createDirectory(at: ConversionLog.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ConversionLog.folder)
                }
                Button("입력 기록 지우기") { DevTypingLog.delete() }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("로그인 시 열기", isOn: $model.launchAtLogin)
                Spacer()
                Button("처음 안내 다시 보기") { OnboardingWindow.open(model: model) }
            }
            if model.launchAtLoginNeedsApproval {
                HStack {
                    Text("시스템 설정에서 꺼져 있습니다.").font(.caption).foregroundStyle(.secondary)
                    Button("로그인 항목 열기…") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link).font(.caption)
                }
            }
            Text("버전 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-") (빌드 \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-")) · 일시정지 ⌃⌥⌘P")
                .font(.caption).foregroundStyle(.secondary)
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
            Text("잘못 기억한 단어는 지우면 다음부터 처음처럼 판단합니다.")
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

import AppKit
import SwiftUI
import ServiceManagement

/// The settings window's tabs: what most people change, the word lists, and the rest.
enum SettingsTab: String, CaseIterable {
    case general = "일반"
    case words = "단어"
    case advanced = "고급"

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .words: "character.book.closed"
        case .advanced: "slider.horizontal.3"
        }
    }
}

/// The settings window: the macOS preferences layout, a toolbar with one icon per tab. A
/// plain window rather than a SwiftUI Settings scene: a menu bar app has no app menu to
/// reach one, and it must come to the front over the app in use.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?
    private static var tabs: NSTabViewController?

    static func open(model: AppModel, tab: SettingsTab? = nil) {
        StatusItemController.shared?.close()
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            for item in SettingsTab.allCases {
                let view: AnyView = switch item {
                case .general: AnyView(GeneralSettings(model: model))
                case .words: AnyView(WordSettings(model: model))
                case .advanced: AnyView(AdvancedSettings(model: model))
                }
                let hosting = NSHostingController(rootView: view.frame(width: 520, height: 600))
                // The tab view sizes the window to each tab's preferred size, not to the view's
                // frame: without this it came out 900×450.
                hosting.sizingOptions = [.preferredContentSize]
                hosting.preferredContentSize = CGSize(width: 520, height: 600)
                let tabItem = NSTabViewItem(viewController: hosting)
                tabItem.label = item.rawValue
                tabItem.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.rawValue)
                tabs.addTabViewItem(tabItem)
            }
            let window = NSWindow(contentViewController: tabs)
            window.title = "키보드잇다 설정"
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.center()
            self.tabs = tabs
            self.window = window
        }
        if let tab, let index = SettingsTab.allCases.firstIndex(of: tab) { tabs?.selectedTabViewItemIndex = index }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

#if DEBUG
extension SettingsWindow {
    /// Each tab as a PNG, light and dark, for `--render-menu`.
    static func renderTabs(model: AppModel, to folder: URL) {
        for tab in SettingsTab.allCases {
            for dark in [false, true] {
                let view: AnyView = switch tab {
                case .general: AnyView(GeneralSettings(model: model))
                case .words: AnyView(WordSettings(model: model))
                case .advanced: AnyView(AdvancedSettings(model: model))
                }
                let host = NSHostingView(rootView: view.frame(width: 520, height: 560))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = CGRect(x: 0, y: 0, width: 520, height: 560)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent("settings-\(tab.rawValue)\(dark ? "-dark" : "").png"))
            }
        }
    }
}
#endif

private struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary) }
}

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("시작") {
                Toggle(isOn: $model.launchAtLogin) {
                    Text("Mac에 로그인하면 자동으로 켜기")
                    Text("Mac을 다시 켜도 키보드잇다가 메뉴 막대에 바로 켜집니다.")
                }
                if model.launchAtLoginNeedsApproval {
                    LabeledContent {
                        Button("로그인 항목 열기") { SMAppService.openSystemSettingsLoginItems() }
                    } label: {
                        Text("시스템 설정에서 꺼져 있습니다")
                        Text("시스템 설정 › 일반 › 로그인 항목에서 키보드잇다를 켜 주세요.")
                    }
                }
            }
            .onAppear { model.refreshLaunchAtLogin() }
            Section("변환") {
                Toggle("자동 변환 (띄어쓰기에서 바로잡기)", isOn: $model.automatic)
                Toggle("확실하면 치는 중에 바로 바꾸기", isOn: $model.switchWhileTyping)
                    .disabled(!model.automatic)
                Toggle("처음 2~4키로 언어를 알아채 바꾸기", isOn: $model.earlySwitch)
                    .disabled(!model.automatic || !model.switchWhileTyping)
                Caption("메뉴의 \"치는 중에 바로 바꾸기\"는 위 두 가지를 함께 켜고 끕니다. 처음 2~4키가 다른 언어일 가능성이 훨씬 높으면(dk → 아) 띄어쓰기 전에 바꾸고 입력 소스도 바꿔, 나머지는 맞는 언어로 쳐집니다. 단어가 끝나면 단어 전체로 다시 판단해 틀렸으면 되돌립니다. 오른쪽 ⌘로 고치거나 되돌리면 그 단어를 기억하고, 그 앱·입력칸에서는 그쪽 언어로 조금 기웁니다.")
            }
            Section("치는 중 말풍선") {
                Picker("말풍선", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                    ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.shortLabel).tag($0) }
                }
                .pickerStyle(.segmented)
                Caption(model.previewMode == .always
                        ? "치는 단어를 첫 키부터 다른 언어로 읽어 보여 줍니다(ㅔ → p, ㅔ개 → pro). 오른쪽 ⌘로 바로 바꿉니다."
                        : "다른 언어 상태로 치는 것 같거나 띄어쓰기에서 바뀔 단어일 때만 보여 줍니다.")
                Picker("세로", selection: $model.previewVertical) {
                    ForEach(PreviewPlacement.Vertical.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!model.showsPreview)
                Picker("가로", selection: $model.previewHorizontal) {
                    ForEach(PreviewPlacement.Horizontal.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!model.showsPreview)
                PlacementSample(placement: PreviewPlacement(vertical: model.previewVertical,
                                                            horizontal: model.previewHorizontal))
                    .opacity(model.showsPreview ? 1 : 0.4)
            }
            Section("한글 자동완성 (Tab)") {
                Toggle("치는 한글 단어를 Tab으로 끝내기", isOn: $model.completesWords)
                Toggle("내가 친 단어로 더 잘 맞히기", isOn: $model.completionLearns)
                    .disabled(!model.completesWords)
                Caption("세 번째 키부터 끝낼 단어가 확실하면 `있스` 옆에 `한 있습니다 ⇥`처럼 뜹니다. 그때 Tab을 누르면 끝까지 쳐 줍니다. 말풍선이 없으면 Tab은 원래대로 동작합니다. \"내가 친 단어\"를 켜면 친 한글 단어와 그 앞 단어를 이 Mac에만 저장해(\(model.myWordCount)개) 자주 쓰는 말을 먼저 맞힙니다.")
                Button("내 단어 지우기") { model.clearMyWords() }
                    .disabled(model.myWordCount == 0)
            }
            Section("되돌아가 확인") {
                Toggle("커서를 단어 뒤로 되돌리면 다른 언어로 읽어 보여 주기", isOn: $model.showsCheck)
                Caption("화살표나 클릭으로 단어 바로 뒤에 커서를 두면 `ㅡㅇ약` 옆에 `A mddir ⌘`처럼 뜹니다. 맞으면 오른쪽 ⌘로 바꿉니다.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct WordSettings: View {
    @ObservedObject var model: AppModel
    @State private var newWord = ""

    var body: some View {
        Form {
            Section("학습한 단어 \(model.learnedList.count)개") {
                if model.learnedList.isEmpty {
                    Caption("오른쪽 ⌘로 고치거나 되돌린 단어가 여기 쌓입니다.")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(model.learnedList) { entry in
                                HStack {
                                    Text(entry.headKeys != nil ? "A한" : entry.meant == .korean ? "한" : "A")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22)
                                    Text(entry.reading)
                                    Text("· \(entry.other) 아님").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("지우기") { model.forget(entry.keys) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                    Button("학습한 단어 모두 지우기") { model.forgetLearnedWords() }
                }
            }
            Section("설치된 프로그램 이름 \(model.programNames.count)개 (항상 영어)") {
                Caption("이 Mac의 앱과 터미널 명령 이름입니다. 한글 상태로 쳐도 영어로 바꾸고, 영문 상태로 치면 그대로 둡니다. 조사가 붙으면 조사만 한글로 둡니다(ghostty가).")
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 4) {
                        ForEach(model.programNames, id: \.self) { name in
                            HStack(spacing: 4) {
                                Text(name).lineLimit(1)
                                Button {
                                    model.excludeProgramName(name)
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.borderless)
                                .help("이 이름은 고정하지 않기")
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
                HStack {
                    TextField("직접 추가 (영어 단어)", text: $newWord)
                        .onSubmit { model.addEnglishWord(newWord); newWord = "" }
                    Button("추가") { model.addEnglishWord(newWord); newWord = "" }
                    Button("다시 읽기") { model.readProgramNames() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AdvancedSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("앱별로 끄기") {
                if model.disabledApps.isEmpty {
                    Caption("메뉴의 \"이 앱에서는 끄기\"로 끈 앱이 여기 보입니다. 원격 데스크톱·가상 머신·잠금 화면에서는 늘 꺼져 있습니다.")
                } else {
                    ForEach(model.disabledApps.sorted(), id: \.self) { id in
                        LabeledContent {
                            Button("다시 켜기") { model.setDisabled(id, false) }
                        } label: {
                            Text(AppName.of(id))
                            Text(id)
                        }
                    }
                }
            }
            Section {
                Toggle(isOn: $model.showsSystemIndicator) {
                    Text("macOS 입력 소스 표시 (커서 옆 한/A)")
                    Text("키보드잇다가 입력 소스를 바꿀 때마다 macOS가 커서 옆에 한/A를 띄웁니다. 빠르게 여러 번 바뀌면 이 표시를 그리는 macOS 프로그램이 CPU를 계속 쓰며 멈추는 일이 있어(2026-10 확인) 꺼 두기를 권합니다. 켜 두든 꺼 두든 그 프로그램이 30초 동안 CPU를 평균 10% 넘게 쓰면 키보드잇다가 바로 다시 시작시킵니다(표시만 그리는 프로그램이라 잃는 것이 없습니다).")
                }
            } header: {
                Text("macOS 표시")
            }
            Section("입력 소스 전환") {
                Picker("전환 방식", selection: $model.switchMethod) {
                    ForEach(SwitchMethod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("바꾸기 전에 화면 글자 확인", isOn: $model.checkScreen)
            }
            Section("문제 해결") {
                LabeledContent {
                    Button("초기화") { model.resetAll() }
                } label: {
                    Text("상태 초기화")
                    Text("단축키 ⌃⌥⌘R · 일시정지는 ⌃⌥⌘P")
                }
                LabeledContent {
                    Button("다시 보기") { OnboardingWindow.open(model: model) }
                } label: {
                    Text("처음 안내")
                    Text("입력 소스·권한 확인과 사용법")
                }
            }
            Section("개발용 (정식 배포 전에 없어짐)") {
                Toggle(isOn: $model.devTypingLog) {
                    Text("치는 단어와 판정·변환 결과를 모두 저장")
                    Text("~/Library/Logs/keyboard-itda/typing-dev.jsonl, 이 Mac에만. 비밀번호 칸·잠금 화면·원격·가상 머신 앱은 저장하지 않습니다.")
                }
                LabeledContent {
                    HStack {
                        Button("폴더 열기") {
                            try? FileManager.default.createDirectory(at: ConversionLog.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(ConversionLog.folder)
                        }
                        Button("입력 기록 지우기") { DevTypingLog.delete() }
                    }
                } label: {
                    Text("기록 파일")
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// An app's name from its bundle identifier, or the identifier when it is not installed.
enum AppName {
    static func of(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// A line of text with a caret and the label where the chosen placement puts it.
private struct PlacementSample: View {
    let placement: PreviewPlacement

    var body: some View {
        let caret = CGRect(x: 150, y: 44, width: 0, height: 18)
        let label = placement.frame(of: CGSize(width: 82, height: 20), caret: caret)
        ZStack(alignment: .topLeading) {
            Text("오늘은 치명ㄷ가")
                .font(.system(size: 14))
                .frame(width: 150, height: 18, alignment: .trailing)
                .offset(x: 0, y: caret.minY)
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 2, height: caret.height)
                .offset(x: caret.minX, y: caret.minY)
            HStack(spacing: 5) {
                Text("한").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                Text("claude가").font(.system(size: 12, weight: .medium))
            }
            .frame(width: label.width, height: label.height)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .shadow(radius: 1)
            .offset(x: label.minX, y: label.minY)
        }
        .frame(width: 300, height: 106, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }
}

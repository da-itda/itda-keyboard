import AppKit
import SwiftUI

/// The settings window. A plain window rather than a SwiftUI Settings scene: a menu bar
/// app has no app menu to reach one, and it must come to the front over the app in use.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func open(model: AppModel) {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "keyboard-itda 설정"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var newWord = ""

    var body: some View {
        Form {
            Section("변환") {
                Toggle("자동 변환 (띄어쓰기에서 바로잡기)", isOn: $model.automatic)
                Toggle("확실하면 치는 중에 바로 바꾸기", isOn: $model.switchWhileTyping)
                    .disabled(!model.automatic)
                Toggle("처음 2~4키로 언어를 알아채 바꾸기", isOn: $model.earlySwitch)
                    .disabled(!model.automatic || !model.switchWhileTyping)
                Text("어느 단어도 그렇게 시작하지 않는 키(dkssu → 안녀)거나, 처음 2~4키가 다른 언어일 가능성이 훨씬 높으면(dk → 아) 띄어쓰기 전에 바꾸고 입력 소스도 바꿔, 나머지는 맞는 언어로 쳐집니다. 단어가 끝나면 단어 전체로 다시 판단해 틀렸으면 되돌립니다. 바로 입력 소스를 되돌리거나 오른쪽 ⌘로 되돌리면 그 단어를 기억하고, 그 앱·입력칸에서는 그쪽 언어로 조금 기웁니다(주소창은 처음부터 영어 쪽).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("설치된 프로그램 이름 \(model.programNames.count)개 (항상 영어)") {
                Text("이 Mac의 앱과 터미널 명령 이름입니다. 한글 상태로 쳐도 영어로 바꾸고, 영문 상태로 치면 그대로 둡니다. 조사가 붙으면 조사만 한글로 둡니다(ghostty가).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                .frame(maxHeight: 140)
                HStack {
                    TextField("직접 추가 (영어 단어)", text: $newWord)
                        .onSubmit { model.addEnglishWord(newWord); newWord = "" }
                    Button("추가") { model.addEnglishWord(newWord); newWord = "" }
                    Button("다시 읽기") { model.readProgramNames() }
                }
            }
            Section("학습한 단어 \(model.learnedList.count)개") {
                if model.learnedList.isEmpty {
                    Text("오른쪽 ⌘로 고치거나 되돌린 단어가 여기 쌓입니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(model.learnedList) { entry in
                                HStack {
                                    Text(entry.meant == .korean ? "한" : "A")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16)
                                    Text(entry.reading)
                                    Text("· \(entry.other) 아님")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("지우기") { model.forget(entry.keys) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                }
            }
            Section("개발용 입력 기록") {
                Toggle("치는 단어와 판정·변환 결과를 모두 저장 (개발 기간에만)", isOn: $model.devTypingLog)
                Text("~/Library/Logs/keyboard-itda/typing-dev.jsonl 에 이 Mac에만 저장합니다. 비밀번호 칸과 원격·가상 머신 앱은 저장하지 않습니다. 정식 배포 전에 이 기능은 없어집니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("기록 파일 지우기") { DevTypingLog.delete() }
            }
            Section("되돌아가 확인") {
                Toggle("커서를 단어 뒤로 되돌리면 다른 언어로 읽어 보여 주기", isOn: $model.showsCheck)
                Toggle("macOS 입력 소스 표시 (커서 옆 한/A)", isOn: $model.showsSystemIndicator)
                Text("keyboard-itda가 입력 소스를 바꿀 때마다 macOS가 커서 옆에 한/A를 띄웁니다. 빠르게 여러 번 바뀌면 이 표시를 그리는 macOS 프로그램이 CPU를 계속 쓰는 일이 있어 기본으로 꺼 둡니다. 앱을 끄면 원래 설정으로 돌아갑니다.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("화살표나 클릭으로 단어 바로 뒤에 커서를 두면 `ㅡㅇ약` 옆에 `A mddir ⌘`처럼 뜹니다. 맞으면 오른쪽 ⌘로 바꿉니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("입력 중 미리보기") {
                Picker("치는 중 말풍선", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                    ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Text(model.previewMode == .always
                     ? "치는 단어를 첫 키부터 다른 언어로 읽어 보여 줍니다(ㅔ → p, ㅔ개 → pro). 오른쪽 ⌘로 바로 바꿉니다."
                     : "다른 언어 상태로 치는 것 같거나 띄어쓰기에서 바뀔 단어일 때만 보여 줍니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                Text("터미널(Ghostty 등)은 커서 위치를 알려 주지 않아, 방금 친 글자를 화면에서 찾아 위치를 정합니다. 못 찾으면 창 왼쪽 아래에 뜹니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 720)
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

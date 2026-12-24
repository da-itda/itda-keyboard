import AppKit
import Combine
import SwiftUI

/// The first launch: what keyboard-itda does, whether the input sources it needs are on,
/// the two permissions, and how to use it (spec 2.4, M4 온보딩). Shown once; Settings →
/// 고급 shows it again.
@MainActor
enum OnboardingWindow {
    private static var window: NSWindow?

    static func open(model: AppModel) {
        StatusItemController.shared?.close()
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: OnboardingView(model: model) {
                close()
            }))
            window.title = "키보드잇다 시작하기"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() {
        UserDefaults.standard.set(true, forKey: "onboardingDone")
        window?.close()
    }

    static var isDone: Bool { UserDefaults.standard.bool(forKey: "onboardingDone") }
}

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    let finish: () -> Void
    @State var step = 0
    @State private var sources = InputSources.check()
    /// Permissions are granted in System Settings, so they are looked at again while this
    /// window is open.
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private let steps = ["소개", "입력 소스", "권한", "사용법"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { index in
                    Text(steps[index])
                        .font(.caption)
                        .foregroundStyle(index == step ? .primary : .secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(index == step ? Color.accentColor.opacity(0.15) : .clear, in: Capsule())
                }
            }
            .padding(.bottom, 16)

            Group {
                switch step {
                case 0: introduction
                case 1: inputSources
                case 2: permissions
                default: usage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                if step > 0 { Button("이전") { step -= 1 } }
                Spacer()
                if step < steps.count - 1 {
                    Button("다음") { step += 1 }.keyboardShortcut(.defaultAction)
                } else {
                    Button("시작하기") { finish() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 460, height: 380)
        .onReceive(tick) { _ in
            model.refreshPermissions()
            sources = InputSources.check()
        }
    }

    // MARK: Steps

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("잘못된 입력 상태로 친 글자를 바로잡습니다").font(.title3.bold())
            Text("한/영 키를 누를 필요가 없습니다. 한글 상태로 영어를, 영문 상태로 한글을 쳐도 멈추지 말고 그대로 치세요. 띄어쓰기를 누르면 맞는 언어로 바꾸고 입력 소스도 바꿔 둡니다. 확실하면 치는 중에 바로 바꿉니다.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Example(typed: "dkssudgktpdy", fixed: "안녕하세요")
                Example(typed: "햐소ㅕㅠ", fixed: "github")
                Example(typed: "pythondms", fixed: "python은")
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            Text("치는 내용은 이 Mac 밖으로 나가지 않습니다. 저장하는 것은 직접 고친 단어와, 필요할 때 그 앞뒤 단어뿐입니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var inputSources: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("입력 소스").font(.title3.bold())
            Text("키보드잇다는 한국어 2벌식과 영어(ABC 또는 미국) 사이에서 동작합니다.")
                .foregroundStyle(.secondary)
            Status(ok: sources.hasTwoSetKorean, text: "한국어 2벌식",
                   missing: "켜져 있지 않습니다. 시스템 설정 → 키보드 → 입력 소스에서 추가해 주세요.")
            Status(ok: sources.hasEnglish, text: "ABC 또는 미국 자판",
                   missing: "켜져 있지 않습니다. 시스템 설정 → 키보드 → 입력 소스에서 추가해 주세요.")
            if !sources.unsupportedKorean.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("지원하지 않는 한국어 입력기: \(sources.unsupportedKorean.joined(separator: ", "))",
                          systemImage: "exclamationmark.triangle")
                    Text("세벌식이나 구름 같은 다른 입력기로 친 글자는 2벌식으로 잘못 읽을 수 있습니다. 그 입력기를 쓰는 동안에는 키보드잇다를 일시정지하는 것이 좋습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(.orange)
            }
            if !sources.hasTwoSetKorean || !sources.hasEnglish {
                Button("키보드 설정 열기") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("권한 두 가지").font(.title3.bold())
            Text("키를 따라가려면 입력 모니터링이, 잘못 친 글자를 지우고 다시 쓰려면 손쉬운 사용이 필요합니다. 시스템 설정에서 키보드잇다를 켜 주세요.")
                .foregroundStyle(.secondary)
            PermissionRow(granted: model.inputMonitoring, title: "입력 모니터링") { Permissions.openInputMonitoringSettings() }
            PermissionRow(granted: model.accessibility, title: "손쉬운 사용") { Permissions.openAccessibilitySettings() }
            if model.needsRelaunch {
                Button("권한이 반영되지 않았습니다 — 다시 시작") { model.relaunch() }
            }
            Text("비밀번호 칸, 잠금 화면, 원격 데스크톱·가상 머신에서는 키를 따라가지 않습니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("이렇게 씁니다").font(.title3.bold())
            Tip(icon: "text.cursor", title: "한/영 키 없이 그대로 치기", text: "잘못된 상태로 쳐도 멈추지 마세요. 커서 옆에 바뀔 단어와 \"그대로 치세요\"가 보이면 띄어쓰기에서 바뀝니다.")
            Tip(icon: "command", title: "오른쪽 ⌘ 한 번", text: "놓친 단어를 바꾸고, 방금 바뀐 단어는 되돌립니다. 고친 단어는 기억합니다.")
            Tip(icon: "keyboard", title: "메뉴 막대의 \"잇\" 키 아이콘", text: "자동 변환·말풍선을 켜고 끄고, 일시정지(⌃⌥⌘P)합니다.")
        }
    }
}

private struct Example: View {
    let typed: String
    let fixed: String
    var body: some View {
        HStack(spacing: 8) {
            Text(typed).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
            Text(fixed).font(.body.bold())
        }
    }
}

private struct Status: View {
    let ok: Bool
    let text: String
    let missing: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(text, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .red)
            if !ok { Text(missing).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct PermissionRow: View {
    let granted: Bool
    let title: String
    let open: () -> Void
    var body: some View {
        HStack {
            Label(title, systemImage: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? .green : .primary)
            Spacer()
            if granted {
                Text("허용됨").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("시스템 설정 열기", action: open)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct Tip: View {
    let icon: String
    let title: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).bold()
                Text(text).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

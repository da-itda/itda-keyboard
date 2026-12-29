import AppKit
import SwiftUI

/// The menu bar panel, laid out as the user's example (2026-12-23, Llama's menu): a name with
/// a status dot and one line under it, a link at the top right, small grey section titles,
/// rows with a round grey icon, a title, a grey line and a control or chevron at the right,
/// and the version with Settings and Quit at the bottom. Everything else lives in Settings.
struct MenuPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Separator()
            if needsPermission {
                permission
            } else {
                SectionTitle("최근 고친 단어")
                recent
                Separator()
                SectionTitle("변환")
                ToggleRow(icon: "keyboard", title: "자동 변환", subtitle: "띄어쓰기에서 잘못 친 단어 바로잡기",
                          isOn: $model.automatic)
                ToggleRow(icon: "bolt", title: "치는 중에 바로 바꾸기", subtitle: "처음 몇 키로 알아채 바로 바꿈",
                          isOn: Binding(get: { model.switchesWhileTyping }, set: { model.switchesWhileTyping = $0 }))
                    .disabled(!model.automatic)
                    .opacity(model.automatic ? 1 : 0.5)
                previewRow
                appRow
                Separator()
                Button {
                    SettingsWindow.open(model: model, words: true)
                } label: {
                    Row(icon: .symbol("book.closed"), title: "학습한 단어", badge: "\(model.learnedCount)",
                        subtitle: "오른쪽 ⌘로 고친 단어") {
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            Separator()
            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(width: 340)
        .background(PanelBackground())
    }

    // MARK: Parts

    private var needsPermission: Bool {
        !model.accessibility || !model.inputMonitoring || !model.tapRunning
    }

    private var status: (text: String, color: Color) {
        if needsPermission { return ("권한이 필요합니다", .orange) }
        if model.isPaused { return ("일시정지됨", .gray) }
        if model.inExcludedApp { return ("이 앱에서는 꺼져 있음", .gray) }
        // Secure input: macOS hands no keys to any keyboard helper until that app lets go.
        if let reason = model.restReason, reason.hasPrefix("보안 입력") { return ("쉬는 중: \(reason)", .gray) }
        if !model.packLoaded { return ("준비 중", .yellow) }
        return ("동작 중", .green)
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("키보드잇다").font(.headline)
                    Circle().fill(status.color).frame(width: 7, height: 7).accessibilityLabel(status.text)
                }
                Text("\(model.sourceName) · \(status.text)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if !needsPermission {
                Button(model.isPaused ? "다시 켜기" : "일시정지") { model.togglePause() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.bottom, 12)
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle("권한")
            PermissionRow(icon: "accessibility", title: "손쉬운 사용", subtitle: "단어를 고치는 데 필요",
                          granted: model.accessibility) { Permissions.openAccessibilitySettings() }
            PermissionRow(icon: "keyboard", title: "입력 모니터링", subtitle: "치는 키를 따라가는 데 필요",
                          granted: model.inputMonitoring) { Permissions.openInputMonitoringSettings() }
            if model.needsRelaunch {
                Button("권한이 반영되지 않았습니다. 다시 시작") { model.relaunch() }
                    .controlSize(.small)
                    .padding(.top, 6)
            }
        }
    }

    private var recent: some View {
        Group {
            if let fix = model.lastFix {
                Row(icon: .symbol("arrow.uturn.backward"), title: "\(fix.from) → \(fix.to)", badge: fix.kind,
                    subtitle: "오른쪽 ⌘로 되돌리기") { EmptyView() }
            } else {
                Row(icon: .symbol("arrow.uturn.backward"), title: "아직 없습니다", badge: nil,
                    subtitle: "놓친 단어는 오른쪽 ⌘로 고칩니다") { EmptyView() }
            }
        }
    }

    private var previewRow: some View {
        Row(icon: .symbol("text.bubble"), title: "말풍선", badge: nil, subtitle: "다른 언어로 읽어 보여 주기") {
            Picker("", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.shortLabel).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
    }

    /// The app in front, with its own icon: turning keyboard-itda off there.
    @ViewBuilder private var appRow: some View {
        if !model.frontAppID.isEmpty {
            let icon: RowIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: model.frontAppID)
                .map { .image(NSWorkspace.shared.icon(forFile: $0.path)) } ?? .symbol("app")
            if model.frontAppAlwaysExcluded {
                Row(icon: icon, title: model.frontAppName, badge: nil, subtitle: "이 앱에서는 항상 꺼져 있습니다") { EmptyView() }
            } else {
                Row(icon: icon, title: "\(model.frontAppName)에서 쓰기", badge: nil, subtitle: "끄면 이 앱의 키는 건드리지 않음") {
                    MiniSwitch(isOn: Binding(get: { !model.disabledApps.contains(model.frontAppID) },
                                             set: { model.setDisabledForFrontApp(!$0) }))
                }
            }
        }
    }

    /// Said in the footer while the development log is on; only a build that has one can say it.
    private var recording: String {
        #if DEVLOG
        model.devTypingLog ? " · 입력 기록 중" : ""
        #else
        ""
        #endif
    }

    private var footer: some View {
        HStack {
            Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-") · 빌드 \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-")\(recording)")
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("설정") { SettingsWindow.open(model: model) }
                .keyboardShortcut(",", modifiers: .command)
            Button("종료") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.top, 10)
    }
}

private struct Separator: View {
    var body: some View { Divider().padding(.vertical, 8) }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).padding(.bottom, 4)
    }
}

/// White in light mode and a dark grey in dark mode, as the example's panel.
private struct PanelBackground: View {
    var body: some View {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(calibratedWhite: 0.17, alpha: 1)
                : NSColor(calibratedWhite: 1, alpha: 1)
        })
    }
}

enum RowIcon {
    case symbol(String)
    case image(NSImage)
}

/// A round grey icon (or an app's own icon), a title with a small badge, a grey line under
/// it, and a control at the right.
private struct Row<Trailing: View>: View {
    let icon: RowIcon
    let title: String
    let badge: String?
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch icon {
                case .symbol(let name):
                    Image(systemName: name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                case .image(let image):
                    Image(nsImage: image).resizable().frame(width: 30, height: 30)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.15)))
                    }
                }
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct MiniSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
    }
}

private struct ToggleRow: View {
    let icon: String
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(icon: .symbol(icon), title: title, badge: nil, subtitle: subtitle) { MiniSwitch(isOn: $isOn) }
    }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let granted: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Row(icon: .symbol(icon), title: title, badge: granted ? "허용됨" : nil, subtitle: subtitle) {
                Image(systemName: granted ? "checkmark" : "arrow.up.forward")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
        .disabled(granted)
    }
}

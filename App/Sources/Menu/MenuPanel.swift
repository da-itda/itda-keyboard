import AppKit
import SwiftUI

/// The menu bar panel: the state at the top, the few switches people change, the last fix,
/// and Settings and Quit at the bottom. Everything else lives in Settings.
struct MenuPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if needsPermission {
                Divider().padding(.vertical, 10)
                permissionCard
            } else {
                Divider().padding(.vertical, 10)
                SectionTitle("변환")
                ToggleRow(icon: "keyboard", tint: .blue, title: "자동 변환", subtitle: "띄어쓰기에서 잘못 친 단어 바로잡기",
                          isOn: $model.automatic)
                ToggleRow(icon: "bolt.fill", tint: .orange, title: "치는 중에 바로 바꾸기", subtitle: "처음 몇 키로 알아채 바로 바꿈",
                          isOn: Binding(get: { model.switchesWhileTyping }, set: { model.switchesWhileTyping = $0 }))
                    .disabled(!model.automatic)
                    .opacity(model.automatic ? 1 : 0.5)
                previewRow

                Divider().padding(.vertical, 10)
                SectionTitle("최근")
                recentRow
                Button {
                    SettingsWindow.open(model: model, tab: .words)
                } label: {
                    Row(icon: "book.closed.fill", tint: .teal, title: "학습한 단어 \(model.learnedCount)개", subtitle: "오른쪽 ⌘로 고친 단어") {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)

                appRow
            }
            Divider().padding(.vertical, 10)
            footer
        }
        .padding(14)
        .frame(width: 320)
        .background(PanelBackground())
    }

    // MARK: Parts

    private var needsPermission: Bool {
        !model.accessibility || !model.inputMonitoring || !model.tapRunning
    }

    private var status: (text: String, color: Color) {
        if needsPermission { return ("권한 필요", .orange) }
        if model.isPaused { return ("일시정지", .gray) }
        if model.inExcludedApp { return ("이 앱에서는 꺼짐", .gray) }
        // Secure input: macOS hands no keys to any keyboard helper until that app lets go.
        if let reason = model.restReason, reason.hasPrefix("보안 입력") { return ("쉬는 중: \(reason)", .gray) }
        if !model.packLoaded { return ("준비 중", .yellow) }
        return ("동작 중", .green)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("키보드잇다").font(.headline)
                    Circle().fill(status.color).frame(width: 7, height: 7)
                    Text(status.text).font(.caption).foregroundStyle(.secondary)
                }
                Text("입력 소스: \(model.sourceName)").font(.caption).foregroundStyle(.secondary)
                if model.devTypingLog {
                    Text("● 개발용 입력 기록 중").font(.caption2).foregroundStyle(.red)
                }
            }
            Spacer()
            if !needsPermission {
                Button(model.isPaused ? "다시 켜기" : "일시정지") { model.togglePause() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("권한이 필요합니다").font(.callout.bold())
            Text("키를 따라가고 단어를 고치려면 두 권한이 모두 있어야 합니다.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("손쉬운 사용 \(model.accessibility ? "✓" : "열기")") { Permissions.openAccessibilitySettings() }
                    .disabled(model.accessibility)
                Button("입력 모니터링 \(model.inputMonitoring ? "✓" : "열기")") { Permissions.openInputMonitoringSettings() }
                    .disabled(model.inputMonitoring)
            }
            .controlSize(.small)
            if model.needsRelaunch {
                Button("권한이 반영되지 않았습니다 — 다시 시작") { model.relaunch() }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var previewRow: some View {
        Row(icon: "text.bubble.fill", tint: .purple, title: "말풍선", subtitle: nil) {
            Picker("", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.shortLabel).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 170)
        }
    }

    private var recentRow: some View {
        Group {
            if let fix = model.lastFix {
                Row(icon: "arrow.uturn.backward", tint: .green, title: "\(fix.from) → \(fix.to)",
                    subtitle: "\(fix.kind) · 오른쪽 ⌘로 되돌리기") { EmptyView() }
            } else {
                Row(icon: "arrow.uturn.backward", tint: .green, title: "아직 고친 단어가 없습니다",
                    subtitle: "놓친 단어는 오른쪽 ⌘로 고칩니다") { EmptyView() }
            }
        }
    }

    /// Small on purpose: turning keyboard-itda off for an app is rarely needed.
    @ViewBuilder private var appRow: some View {
        if !model.frontAppID.isEmpty {
            if model.frontAppAlwaysExcluded {
                Text("\(model.frontAppName)에서는 항상 꺼져 있습니다")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 6)
            } else {
                Toggle(isOn: Binding(get: { model.disabledApps.contains(model.frontAppID) },
                                     set: { model.setDisabledForFrontApp($0) })) {
                    Text("\(model.frontAppName)에서는 끄기").font(.caption)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-") · 빌드 \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-")")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("설정") { SettingsWindow.open(model: model) }
            Button("종료") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
    }
}

/// The panel's own background: solid, not the translucent menu material that let the
/// desktop show through, and light or dark with the system.
private struct PanelBackground: View {
    var body: some View {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(calibratedWhite: 0.16, alpha: 1)
                : NSColor(calibratedWhite: 0.975, alpha: 1)
        })
    }
}

/// A colored icon, a title with an optional line under it, and a control.
private struct Row<Trailing: View>: View {
    let icon: String
    var tint: Color = .gray
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1).truncationMode(.middle)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct ToggleRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(icon: icon, tint: tint, title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}

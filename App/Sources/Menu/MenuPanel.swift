import AppKit
import SwiftUI

/// The menu bar panel, in the plain macOS look (as Fast Search Itda): the state at the top,
/// the last fix, the few switches people change, and Settings and Quit at the bottom.
/// System fonts, checkboxes and standard buttons; no colored icons (user, 2026-12-23).
struct MenuPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(15)
            Divider()
            if needsPermission {
                permission.padding(15)
            } else {
                recent.padding(15)
                Divider()
                switches.padding(15)
            }
            Divider()
            footer.padding(12)
        }
        .frame(width: 320)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Parts

    private var needsPermission: Bool {
        !model.accessibility || !model.inputMonitoring || !model.tapRunning
    }

    private var status: (text: String, color: Color) {
        if needsPermission { return ("권한이 필요합니다", .orange) }
        if model.isPaused { return ("일시정지됨", .secondary) }
        if model.inExcludedApp { return ("이 앱에서는 꺼져 있음", .secondary) }
        // Secure input: macOS hands no keys to any keyboard helper until that app lets go.
        if let reason = model.restReason, reason.hasPrefix("보안 입력") { return ("쉬는 중: \(reason)", .secondary) }
        if !model.packLoaded { return ("준비 중", .yellow) }
        return ("동작 중", .green)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("키보드잇다").font(.headline)
                    Circle().fill(status.color).frame(width: 7, height: 7).accessibilityHidden(true)
                }
                Text("\(status.text) · \(model.sourceName)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if model.devTypingLog {
                    Text("개발용 입력 기록 중").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !needsPermission {
                Button(model.isPaused ? "다시 켜기" : "일시정지") { model.togglePause() }
            }
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("키를 따라가고 단어를 고치려면 두 권한이 모두 필요합니다.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("손쉬운 사용\(model.accessibility ? " ✓" : "…")") { Permissions.openAccessibilitySettings() }
                    .disabled(model.accessibility)
                Button("입력 모니터링\(model.inputMonitoring ? " ✓" : "…")") { Permissions.openInputMonitoringSettings() }
                    .disabled(model.inputMonitoring)
            }
            if model.needsRelaunch {
                Button("권한이 반영되지 않았습니다. 다시 시작") { model.relaunch() }
            }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let fix = model.lastFix {
                Label("\(fix.from) → \(fix.to)", systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(fix.kind) · 오른쪽 ⌘로 되돌리기").font(.caption).foregroundStyle(.secondary)
            } else {
                Label("아직 고친 단어가 없습니다", systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.medium))
                Text("놓친 단어는 오른쪽 ⌘로 고칩니다").font(.caption).foregroundStyle(.secondary)
            }
            Button("학습한 단어 \(model.learnedCount)개…") { SettingsWindow.open(model: model, words: true) }
                .buttonStyle(.link)
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("자동 변환", isOn: $model.automatic)
            Toggle("치는 중에 바로 바꾸기",
                   isOn: Binding(get: { model.switchesWhileTyping }, set: { model.switchesWhileTyping = $0 }))
                .disabled(!model.automatic)
            Picker("말풍선", selection: Binding(get: { model.previewMode }, set: { model.previewMode = $0 })) {
                ForEach(AppModel.PreviewMode.allCases, id: \.self) { Text($0.shortLabel).tag($0) }
            }
            .pickerStyle(.menu)
            .fixedSize()
            appToggle
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Turning keyboard-itda off for an app is rarely needed, but it is where it is needed.
    @ViewBuilder private var appToggle: some View {
        if !model.frontAppID.isEmpty {
            if model.frontAppAlwaysExcluded {
                Text("\(model.frontAppName)에서는 항상 꺼져 있습니다")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Toggle("\(model.frontAppName)에서는 끄기",
                       isOn: Binding(get: { model.disabledApps.contains(model.frontAppID) },
                                     set: { model.setDisabledForFrontApp($0) }))
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("설정…") { SettingsWindow.open(model: model) }
                .keyboardShortcut(",", modifiers: .command)
            Button("종료") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

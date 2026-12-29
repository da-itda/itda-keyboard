import AppKit

/// What has to be right before the app touches any key: it runs from where it will stay, and
/// it is the only copy running.
enum LaunchCheck {
    /// False, after saying what to do, when the app was opened inside the disk image, or where
    /// macOS runs a download that was never moved (a read-only copy under a random path).
    /// The permissions and the login item would be tied to a place that is gone tomorrow.
    static func isInPlace() -> Bool {
        let url = Bundle.main.bundleURL
        let readOnly = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        guard readOnly || url.path.contains("/AppTranslocation/") else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "키보드잇다를 응용 프로그램 폴더로 옮겨 주세요"
        alert.informativeText = """
        디스크 이미지 창에서 키보드잇다 아이콘을 Applications 폴더로 끌어다 놓은 뒤, 그 폴더에서 다시 열어 주세요.

        Drag the app to your Applications folder, then open it from there.
        """
        alert.addButton(withTitle: "종료")
        alert.runModal()
        return false
    }

    /// Two copies (one built from source, one downloaded) would both rewrite every word. The
    /// one just opened stays; the other quits and puts the input source back first.
    static func quitOtherCopies() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard !others.isEmpty else { return }
        others.forEach { $0.terminate() }
        let limit = Date().addingTimeInterval(3)
        while others.contains(where: { !$0.isTerminated }), Date() < limit {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }
}

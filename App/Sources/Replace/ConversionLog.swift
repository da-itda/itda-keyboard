import AppKit
import Carbon

/// One line per conversion in ~/Library/Logs/keyboard-itda/conversions.tsv, for the
/// latency and compatibility checks (spec 12). Counts and timings only: the words
/// themselves are never written (spec 13).
struct ConversionRecord {
    enum Result: String {
        case done = "완료"
        case nothingToConvert = "변환할 단어 없음"
        case unsupportedSource = "지원 안 하는 입력 소스"
        case screenMismatch = "화면 불일치로 취소"
    }

    let date = Date()
    /// 자동 (at a word boundary), 스위치 (right ⌘), or 되돌리기 (right ⌘ just after 자동).
    let kind: String
    let app: String
    let direction: String
    let deleteCount: Int
    let insertCount: Int
    /// Whether the screen showed the word before the change.
    let screenCheck: ScreenText.Check
    /// Whether the screen showed the replacement afterwards.
    let resultCheck: ScreenText.Check
    let switchMethod: String
    let commitWaitMs: Double
    /// Hotkey release to the last event posted and the switch requested.
    let replaceMs: Double
    let result: Result

    static let header = "time\tkind\tapp\tdirection\tdeleted\tinserted\tscreen_check\tresult_check\tswitch\tcommit_wait_ms\treplace_ms\tresult"

    var line: String {
        let time = ISO8601DateFormatter().string(from: date)
        return [time, kind, app, direction, String(deleteCount), String(insertCount), screenCheck.rawValue,
                resultCheck.rawValue, switchMethod, String(format: "%.1f", commitWaitMs),
                String(format: "%.1f", replaceMs), result.rawValue].joined(separator: "\t")
    }
}

// The logs below exist only in a build made with `Tools/build_app.py --dev-log`. The app
// people download, and any build without that option, has none of this code: it writes no
// log of its own, with or without words.
#if DEVLOG
enum ConversionLog {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/keyboard-itda", isDirectory: true)
    /// v4: adds the kind column (automatic conversion arrived).
    static let file = folder.appendingPathComponent("conversions-v4.tsv")

    /// The conversion and decision logs, written for everyone, are kept from growing without
    /// end for people who never restart: past 5 MB (months of typing) each becomes
    /// `<name>.old.tsv`, replacing the one before.
    static func trimLogs() {
        for file in [file, DecisionLog.file] {
            guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int,
                  size > 5 * 1024 * 1024 else { continue }
            let old = file.deletingPathExtension().appendingPathExtension("old.tsv")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: file, to: old)
        }
    }

    static func append(_ record: ConversionRecord) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) {
                try (ConversionRecord.header + "\n").write(to: file, atomically: true, encoding: .utf8)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((record.line + "\n").utf8))
        } catch {
            // A log that cannot be written must never stop typing.
        }
    }
}

/// One line per word ended at a boundary in ~/Library/Logs/keyboard-itda/decisions-v1.tsv:
/// why it was or was not converted, so a word the person reports as missed can be traced
/// to a rule. The key count, never the keys (spec 13).
enum DecisionLog {
    static let file = ConversionLog.folder.appendingPathComponent("decisions-v1.tsv")
    static let header = "time\tapp\tscreen\tkeys\tprevious\treason\tmargin\tconverted"
    private static let queue = DispatchQueue(label: "com.keyboarditda.mac.decisions", qos: .utility)

    static func append(app: String, screen: String, keys: Int, previous: String, reason: String,
                       margin: Double, converted: Bool) {
        let line = [ISO8601DateFormatter().string(from: Date()), app, screen, String(keys), previous, reason,
                    String(format: "%.2f", margin), converted ? "예" : "아니오"].joined(separator: "\t")
        queue.async {
            do {
                try FileManager.default.createDirectory(at: ConversionLog.folder, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: file.path) {
                    try (header + "\n").write(to: file, atomically: true, encoding: .utf8)
                }
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data((line + "\n").utf8))
            } catch {
                // A log that cannot be written must never stop typing.
            }
        }
    }
}

/// The development typing log (~/Library/Logs/keyboard-itda/typing-dev.jsonl): what was
/// typed and what keyboard-itda made of it, word by word, so the person's own writing can
/// be gone over for what went wrong. Unlike the logs above it holds the words, so it is
/// written only while the person has it on (menu), never in a password field or an
/// excluded app (the tap follows nothing there), and goes before release (spec 13).
enum DevTypingLog {
    static let file = ConversionLog.folder.appendingPathComponent("typing-dev.jsonl")
    private static let queue = DispatchQueue(label: "com.keyboarditda.mac.typing-dev", qos: .utility)

    static var isOn: Bool { UserDefaults.standard.bool(forKey: "devTypingLog") }

    /// `always`: written even in an excluded app or under secure input, for entries that hold no
    /// typed text (why keyboard-itda is resting, and which app made it).
    static func write(_ event: String, _ fields: [String: Any], always: Bool = false) {
        guard isOn, always || (!ExcludedApps.frontmostIsExcluded && !IsSecureEventInputEnabled()) else { return }
        var entry = fields
        entry["t"] = ISO8601DateFormatter().string(from: Date())
        entry["event"] = event
        entry["app"] = ScreenText.keyAppID ?? "?"
        queue.async {
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
            do {
                try FileManager.default.createDirectory(at: ConversionLog.folder, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: file.path) {
                    FileManager.default.createFile(atPath: file.path, contents: nil,
                                                   attributes: [.posixPermissions: 0o600])
                }
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data + Data("\n".utf8))
            } catch {
                // A log that cannot be written must never stop typing.
            }
        }
    }

    static func delete() {
        queue.async { try? FileManager.default.removeItem(at: file) }
    }
}
#else
enum ConversionLog {
    static func trimLogs() {}
    static func append(_ record: ConversionRecord) {}
}

enum DecisionLog {
    static func append(app: String, screen: String, keys: Int, previous: String, reason: String,
                       margin: Double, converted: Bool) {}
}

/// Takes its arguments unevaluated, so what was typed is not even put together.
enum DevTypingLog {
    static var isOn: Bool { false }
    static func write(_ event: @autoclosure () -> String, _ fields: @autoclosure () -> [String: Any],
                      always: Bool = false) {}
}
#endif

import Foundation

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

    static let header = "time\tapp\tdirection\tdeleted\tinserted\tscreen_check\tresult_check\tswitch\tcommit_wait_ms\treplace_ms\tresult"

    var line: String {
        let time = ISO8601DateFormatter().string(from: date)
        return [time, app, direction, String(deleteCount), String(insertCount), screenCheck.rawValue,
                resultCheck.rawValue, switchMethod, String(format: "%.1f", commitWaitMs),
                String(format: "%.1f", replaceMs), result.rawValue].joined(separator: "\t")
    }
}

enum ConversionLog {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/keyboard-itda", isDirectory: true)
    /// v3: replace_ms no longer includes the 80 ms wait for the result check.
    static let file = folder.appendingPathComponent("conversions-v3.tsv")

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

import Carbon
import KeyboardItdaEngine
import os

/// The TIS side: which input source is on, and switching between the two of the pair.
///
/// v1 pairs Korean two-set with ABC or US only; the buffer assumes US key letters, so a
/// Dvorak or AZERTY layout reports as unsupported rather than converting wrongly.
@MainActor
final class InputSources {
    nonisolated static let koreanID = "com.apple.inputmethod.Korean.2SetKorean"
    nonisolated static let englishIDs = ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]

    /// The source on at launch, put back on quit (spec 11, 상태 복구).
    let startupID: String?
    var onChange: (() -> Void)?
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "input-source")

    init() {
        startupID = Self.currentID()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?() }
        }
    }

    static func currentID() -> String? {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        return property(source, kTISPropertyInputSourceID)
    }

    var currentMode: InputMode? { Self.mode(for: Self.currentID()) }

    static func mode(for id: String?) -> InputMode? {
        guard let id else { return nil }
        if id == koreanID { return .korean }
        if englishIDs.contains(id) { return .english }
        return nil
    }

    /// The English source to switch to: the one on at launch if it was English, else the
    /// first enabled of ABC and US.
    private var englishID: String? {
        if let startupID, Self.englishIDs.contains(startupID) { return startupID }
        return Self.englishIDs.first { Self.source(id: $0) != nil }
    }

    @discardableResult
    func select(_ mode: InputMode, viaFocusedApp: Bool = true) -> Bool {
        let id = mode == .korean ? Self.koreanID : englishID
        guard let id else { return false }
        return select(id: id, viaFocusedApp: viaFocusedApp)
    }

    @discardableResult
    func select(id: String, viaFocusedApp: Bool = true) -> Bool {
        guard let source = Self.source(id: id) else {
            log.error("input source not enabled: \(id, privacy: .public)")
            return false
        }
        // Ask the focused app first, even when the menu bar already shows `id`: after a
        // broken TIS switch the menu bar and the app disagree.
        if viaFocusedApp {
            if FocusedAppSwitch.select(source) { return true }
            log.notice("focused-app switch unavailable, falling back to TIS")
        }
        let status = TISSelectInputSource(source)
        if status != noErr { log.error("TISSelectInputSource failed: \(status)") }
        return status == noErr
    }

    func restoreStartup() {
        if let startupID { select(id: startupID) }
    }

    var isKoreanEnabled: Bool { Self.source(id: Self.koreanID) != nil }
    var isEnglishEnabled: Bool { englishID != nil }

    /// The keyboard input sources the person has on (the Input menu's list): identifier
    /// and name, for onboarding to say what keyboard-itda can work with.
    nonisolated static func enabledKeyboardSources() -> [(id: String, name: String)] {
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]
        else { return [] }
        return list.compactMap { source in
            guard let selectable = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable),
                  Unmanaged<CFBoolean>.fromOpaque(selectable).takeUnretainedValue() == kCFBooleanTrue,
                  let id = property(source, kTISPropertyInputSourceID)
            else { return nil }
            return (id, property(source, kTISPropertyLocalizedName) ?? id)
        }
    }

    /// What onboarding says about the input sources on: the pair keyboard-itda needs, and
    /// Korean input methods it does not read (three-set layouts, third-party ones such as
    /// Gureum), which would be judged as if they were two-set.
    struct Check {
        var hasTwoSetKorean = false
        var hasEnglish = false
        var unsupportedKorean: [String] = []
    }

    nonisolated static func check() -> Check {
        var result = Check()
        for (id, name) in enabledKeyboardSources() {
            if id == koreanID { result.hasTwoSetKorean = true; continue }
            if englishIDs.contains(id) { result.hasEnglish = true; continue }
            let lower = id.lowercased()
            if lower.contains("korean") || lower.contains("hangul") || lower.contains("gureum") {
                result.unsupportedKorean.append(name)
            }
        }
        return result
    }

    nonisolated private static func source(id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]
        else { return nil }
        return list.first
    }

    nonisolated private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}

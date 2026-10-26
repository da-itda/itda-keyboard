import AppKit
import KeyboardItdaEngine
import os

/// Wires the tap, the converter and the input sources together, and holds what the menu
/// shows.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var accessibility = false
    @Published private(set) var inputMonitoring = false
    @Published private(set) var tapRunning = false
    @Published private(set) var needsRelaunch = false
    @Published private(set) var isPaused = false
    @Published private(set) var sourceName = "-"
    @Published private(set) var lastRecord: ConversionRecord?
    @Published var checkScreen = true {
        didSet { converter.checkScreen = checkScreen }
    }
    @Published var switchMethod = SwitchMethod(rawValue: UserDefaults.standard.string(forKey: "switchMethod") ?? "")
        ?? .focusedApp {
        didSet {
            converter.switchMethod = switchMethod
            UserDefaults.standard.set(switchMethod.rawValue, forKey: "switchMethod")
        }
    }

    private let inputSources = InputSources()
    private let monitor = KeyMonitor()
    private lazy var converter = Converter(inputSources: inputSources)
    private var permissionTimer: Timer?
    private let log = Logger(subsystem: "com.keyboarditda.mac", category: "app")

    private init() {}

    func start() {
        converter.switchMethod = switchMethod
        monitor.screenMode = { [inputSources] in inputSources.currentMode }
        monitor.onConvert = { [weak self] triggeredAt in self?.convert(triggeredAt: triggeredAt) }
        monitor.onReset = { [weak self] in self?.resetAll() }
        monitor.onTogglePause = { [weak self] in self?.togglePause() }
        inputSources.onChange = { [weak self] in self?.refreshSource() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.monitor.resetBuffer() }
        }
        refreshSource()
        refreshPermissions()
        if !accessibility || !inputMonitoring { Permissions.request() }
        startTapWhenAllowed()
    }

    func stop() {
        inputSources.restoreStartup()
    }

    func togglePause() {
        isPaused.toggle()
        monitor.isPaused = isPaused
        monitor.resetBuffer()
    }

    /// ⌃⌥⌘R: empty the buffer, resume, put the input source back as it was at launch.
    func resetAll() {
        monitor.resetBuffer()
        isPaused = false
        monitor.isPaused = false
        inputSources.restoreStartup()
        log.info("reset")
    }

    private func convert(triggeredAt: TimeInterval) {
        converter.convert(buffer: monitor.buffer, triggeredAt: triggeredAt) { [weak self] record in
            self?.lastRecord = record
        }
        // Whatever happened, the next word starts fresh.
        monitor.resetBuffer()
    }

    /// The tap cannot be created until Accessibility is granted, and the person grants it
    /// in System Settings while the app runs, so keep trying instead of asking for a relaunch.
    private func startTapWhenAllowed() {
        if monitor.start() {
            tapRunning = true
            return
        }
        refreshPermissions()
        log.notice("event tap unavailable (accessibility \(self.accessibility), input monitoring \(self.inputMonitoring))")
        var attempts = 0
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                self.refreshPermissions()
                attempts += 1
                if self.monitor.start() {
                    self.tapRunning = true
                    self.needsRelaunch = false
                    self.log.notice("event tap started after \(attempts) retries")
                    timer.invalidate()
                } else if attempts == 5, self.accessibility, self.inputMonitoring {
                    // Granted, yet still refused: macOS sometimes applies a fresh grant only
                    // to the next launch of the app.
                    self.needsRelaunch = true
                    self.log.notice("event tap still refused with both permissions granted")
                }
            }
        }
    }

    /// Opens a new copy of the app, then quits this one.
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let bundle = Bundle.main.bundleURL
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
    }

    func refreshPermissions() {
        accessibility = Permissions.accessibility
        inputMonitoring = Permissions.inputMonitoring
        tapRunning = monitor.isRunning
    }

    private func refreshSource() {
        monitor.resetBuffer()
        switch inputSources.currentMode {
        case .korean: sourceName = "한국어 두벌식"
        case .english: sourceName = "영어 (\(InputSources.currentID()?.split(separator: ".").last ?? "?"))"
        case nil: sourceName = "지원 안 함 (\(InputSources.currentID() ?? "?"))"
        }
    }
}

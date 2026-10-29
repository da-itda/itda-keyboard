import Foundation

/// macOS's own input source label by the caret (한/A), drawn by CursorUIViewService on every
/// switch. Quick switches in a row leave that service spinning at 100% CPU with its memory
/// growing until it is killed (probe 2026-10-29: 500 switches 50 ms apart, still 100% ten
/// seconds after). keyboard-itda switches for the person, so the label is off while it runs,
/// unless the person turns it back on; the person's own setting comes back on quit.
///
/// The global preference `TSMLanguageIndicatorEnabled` (`defaults write -g`), as System
/// Settings has no switch for it.
enum SystemIndicator {
    private static let key = "TSMLanguageIndicatorEnabled" as CFString
    /// What the person had before keyboard-itda changed it: "on", "off" or "unset".
    private static let originalKey = "systemIndicatorOriginal"

    /// Shows the label or hides it, keeping the person's own setting the first time.
    static func apply(shown: Bool) {
        if UserDefaults.standard.string(forKey: originalKey) == nil {
            let current = CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool
            UserDefaults.standard.set(current.map { $0 ? "on" : "off" } ?? "unset", forKey: originalKey)
        }
        write(shown ? nil : false)
    }

    /// The person's own setting back, as it was before keyboard-itda.
    static func restore() {
        guard let original = UserDefaults.standard.string(forKey: originalKey) else { return }
        write(original == "unset" ? nil : original == "on")
        UserDefaults.standard.removeObject(forKey: originalKey)
    }

    private static func write(_ value: Bool?) {
        CFPreferencesSetValue(key, value as CFPropertyList?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

/// The service drawing macOS's 한/A label (CursorUIViewService), watched for the stuck
/// state quick switches leave it in: 100% CPU with memory growing until it is killed. It
/// holds nothing of the person's; killed, macOS starts a fresh one when it next needs it.
/// Asked of the kernel (libproc), not of `ps`, so watching costs next to nothing.
struct CursorServiceWatch {
    private var pid: pid_t = 0
    private var lastCPU: UInt64 = 0
    private var lastAt: UInt64 = 0

    /// The service's average CPU share since the last call, in percent; nil the first time
    /// or when it is not running.
    mutating func sample() -> (pid: pid_t, percent: Double)? {
        if pid == 0 || cpuNanoseconds(pid) == nil { pid = Self.findService(); lastAt = 0 }
        guard pid != 0, let cpu = cpuNanoseconds(pid) else { return nil }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        defer { lastCPU = cpu; lastAt = now }
        guard lastAt != 0, now > lastAt, cpu >= lastCPU else { return nil }
        return (pid, Double(cpu - lastCPU) / Double(now - lastAt) * 100)
    }

    private static func findService() -> pid_t {
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
            var name = [CChar](repeating: 0, count: 256)
            proc_name(pid, &name, UInt32(name.count))
            if String(cString: name) == "CursorUIViewService" { return pid }
        }
        return 0
    }

    private func cpuNanoseconds(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return (info.ri_user_time + info.ri_system_time) * UInt64(timebase.numer) / UInt64(timebase.denom)
    }
}

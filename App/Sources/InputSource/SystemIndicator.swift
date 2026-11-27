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
    /// Per process of that name: CPU time when last looked at.
    private var lastCPU: [pid_t: UInt64] = [:]
    private var lastAt: UInt64 = 0

    /// Each such process's average CPU share since the last call, in percent (0 the first
    /// time), and its memory in MB. Every process of that name, not the first found: a
    /// second one stuck beside a quiet one would go unseen.
    mutating func sample() -> [(pid: pid_t, percent: Double, megabytes: Double)] {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        var current: [pid_t: (cpu: UInt64, memory: UInt64)] = [:]
        for pid in Self.findServices() {
            if let usage = Self.usage(pid) { current[pid] = usage }
        }
        defer { lastCPU = current.mapValues(\.cpu); lastAt = now }
        return current.map { pid, usage in
            var percent = 0.0
            if lastAt != 0, now > lastAt, let before = lastCPU[pid], usage.cpu >= before {
                percent = Double(usage.cpu - before) / Double(now - lastAt) * 100
            }
            return (pid, percent, Double(usage.memory) / 1_048_576)
        }
    }

    private static func findServices() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(count, 0))).filter { pid in
            guard pid > 0 else { return false }
            var name = [CChar](repeating: 0, count: 256)
            proc_name(pid, &name, UInt32(name.count))
            return String(cString: name) == "CursorUIViewService"
        }
    }

    /// CPU time in nanoseconds and memory (physical footprint, as Activity Monitor shows)
    /// in bytes.
    static func usage(_ pid: pid_t) -> (cpu: UInt64, memory: UInt64)? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return ((info.ri_user_time + info.ri_system_time) * UInt64(timebase.numer) / UInt64(timebase.denom),
                info.ri_phys_footprint)
    }
}

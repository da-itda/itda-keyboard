import AppKit

/// Apps where keyboard-itda stays out (spec 10.1 item 7): remote desktops and virtual
/// machines pass keys on to another computer, whose input source is not the one on this
/// Mac, so neither the mode nor the screen can be known; and the system's own lock screen
/// and password prompts, where nothing typed is ever followed, logged or replaced (on
/// 2026-10-28 the lock screen was followed like any app). Per-app settings come in M4.
enum ExcludedApps {
    static let bundleIDs: Set<String> = [
        "com.carriez.rustdesk",
        "com.apple.ScreenSharing",
        "com.microsoft.rdc.macos",
        "com.teamviewer.TeamViewer",
        "com.philandro.anydesk",
        "com.realvnc.vncviewer",
        "com.p5sys.jump.mac.viewer",
        "com.parallels.desktop.console",
        "com.vmware.fusion",
        "com.utmapp.UTM",
        "org.virtualbox.app.VirtualBoxVM",
        // The lock screen, screen saver and system password and Touch ID prompts.
        "com.apple.loginwindow",
        "com.apple.ScreenSaver.Engine",
        "com.apple.SecurityAgent",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.coreautha",
    ]

    static var frontmostIsExcluded: Bool {
        guard let app = ScreenText.keyApp else { return false }
        return app.bundleIdentifier.map(bundleIDs.contains) ?? false || isGame(app)
    }

    /// Games read the keys themselves: WASD held to move in Korean mode was taken for words,
    /// and Backspaces and letters went into the game (World of Warcraft, 12 times on
    /// 2026-11-26). Known by the category the app gives itself (public.app-category.games,
    /// role-playing-games, …).
    private static func isGame(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        if let known = gameCache[id] { return known }
        let category = app.bundleURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String }
        let game = category.map { $0.hasPrefix("public.app-category.") && $0.hasSuffix("games") } ?? false
        gameCache[id] = game
        return game
    }

    nonisolated(unsafe) private static var gameCache: [String: Bool] = [:]
}

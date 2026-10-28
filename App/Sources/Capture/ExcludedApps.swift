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
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(bundleIDs.contains) ?? false
    }
}

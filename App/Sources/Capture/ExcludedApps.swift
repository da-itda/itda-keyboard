import AppKit

/// Apps where keyboard-itda stays out (spec 10.1 item 7): remote desktops and virtual
/// machines pass keys on to another computer, whose input source is not the one on this
/// Mac, so neither the mode nor the screen can be known. Per-app settings come in M4.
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
    ]

    static var frontmostIsExcluded: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(bundleIDs.contains) ?? false
    }
}

#!/usr/bin/env python3
"""Build App/ into a signed keyboard-itda.app; optionally install it to ~/Applications.

Unlike clipboard-itda, development builds are signed with Developer ID too: macOS keys the
Accessibility and Input Monitoring grants to the code signature, so an ad-hoc build would
lose both on every rebuild (spec 4.5).
"""
from pathlib import Path
import argparse
import plistlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "App"
APP = PACKAGE / ".build/keyboard-itda.app"
INSTALLED = Path.home() / "Applications/keyboard-itda.app"
EXECUTABLE = "keyboard-itda"
# The bundle identifier is the app's permanent identity: the permissions and settings hang
# off it, so it never changes with the display name or the version.
BUNDLE_ID = "com.keyboarditda.mac"
VERSION = "0.1.0"
BUILD = "77"


def developer_id_identity():
    """The one Developer ID Application identity in the keychain, or an error naming the problem."""
    listing = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"],
                             check=True, capture_output=True, text=True).stdout
    found = [line.split('"')[1] for line in listing.splitlines()
             if '"Developer ID Application:' in line]
    if not found:
        raise SystemExit("no Developer ID Application identity in the keychain")
    if len(found) > 1:
        raise SystemExit("several Developer ID Application identities found; pass --sign-identity:\n  "
                         + "\n  ".join(found))
    return found[0]


def sign(target, identity):
    """Hardened runtime and a secure timestamp, which notarisation will require later anyway."""
    subprocess.run(["codesign", "--force", "--sign", identity, "--options", "runtime", "--timestamp",
                    str(target)], check=True)


def build(identity):
    subprocess.run(["swift", "build", "-c", "release", "--package-path", str(PACKAGE)], check=True)
    if APP.exists():
        shutil.rmtree(APP)
    binaries = APP / "Contents/MacOS"
    binaries.mkdir(parents=True)
    shutil.copy2(PACKAGE / ".build/release" / EXECUTABLE, binaries / EXECUTABLE)
    # The decision engine's data (CC BY-SA 4.0, see its SOURCES.md, which ships with it).
    shutil.copytree(ROOT / "LangPacks/ko-en", APP / "Contents/Resources/LangPacks/ko-en")
    # Drawn by Tools/make_icons.py.
    shutil.copy2(ROOT / "Assets/AppIcon.icns", APP / "Contents/Resources/AppIcon.icns")
    info = {
        "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleName": "keyboard-itda",
        "CFBundleDisplayName": "키보드잇다",
        "CFBundleExecutable": EXECUTABLE,
        "CFBundleIconFile": "AppIcon",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": VERSION,
        "CFBundleVersion": BUILD,
        "CFBundleDevelopmentRegion": "ko",
        "LSMinimumSystemVersion": "14.0",
        "LSUIElement": True,
        "NSHighResolutionCapable": True,
    }
    with (APP / "Contents/Info.plist").open("wb") as output:
        plistlib.dump(info, output)
    sign(APP, identity)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(APP)], check=True)
    return APP


def install(app):
    """Replace the copy in ~/Applications, quitting the running one first."""
    subprocess.run(["pkill", "-x", EXECUTABLE], check=False)
    INSTALLED.parent.mkdir(exist_ok=True)
    if INSTALLED.exists():
        shutil.rmtree(INSTALLED)
    # ditto keeps the signature's extended attributes intact.
    subprocess.run(["ditto", str(app), str(INSTALLED)], check=True)
    return INSTALLED


def main(argv=None):
    parser = argparse.ArgumentParser(description="Build the keyboard-itda menu bar app")
    parser.add_argument("--sign-identity", help="exact codesign identity; omit to use the one Developer ID")
    parser.add_argument("--install", action="store_true", help="copy to ~/Applications, replacing the old copy")
    parser.add_argument("--open", action="store_true", help="launch the installed (or built) app afterwards")
    args = parser.parse_args(argv)
    app = build(args.sign_identity or developer_id_identity())
    if args.install:
        app = install(app)
    if args.open:
        subprocess.run(["open", str(app)], check=True)
    print(app)


if __name__ == "__main__":
    main()

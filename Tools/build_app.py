#!/usr/bin/env python3
"""Build App/ into a signed keyboard-itda.app; optionally install it to ~/Applications.

Unlike clipboard-itda, development builds are signed with Developer ID too: macOS keys the
Accessibility and Input Monitoring grants to the code signature, so an ad-hoc build would
lose both on every rebuild (spec 4.5).

`--release` makes what people download: both Mac chip types, no development log, notarised
by Apple, in a disk image. It publishes nothing.
"""
from pathlib import Path
import argparse
import json
import plistlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "App"
APP = PACKAGE / ".build/keyboard-itda.app"
DIST = PACKAGE / ".build/dist"
INSTALLED = Path.home() / "Applications/keyboard-itda.app"
EXECUTABLE = "keyboard-itda"
# The bundle identifier is the app's permanent identity: the permissions and settings hang
# off it, so it never changes with the display name or the version.
BUNDLE_ID = "com.keyboarditda.mac"
VERSION = "0.1.0"
BUILD = "91"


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


def build(identity, dev_log=False, universal=False):
    command = ["swift", "build", "-c", "release", "--package-path", str(PACKAGE)]
    if dev_log:
        # Its own folder, so neither kind of build ever picks up the other's objects.
        command += ["-Xswiftc", "-DDEVLOG", "--scratch-path", str(PACKAGE / ".build/devlog")]
    elif universal:
        command += ["--arch", "arm64", "--arch", "x86_64", "--scratch-path", str(PACKAGE / ".build/universal")]
    subprocess.run(command, check=True)
    products = Path(subprocess.run(command + ["--show-bin-path"], check=True, capture_output=True,
                                   text=True).stdout.strip())
    if APP.exists():
        shutil.rmtree(APP)
    binaries = APP / "Contents/MacOS"
    binaries.mkdir(parents=True)
    shutil.copy2(products / EXECUTABLE, binaries / EXECUTABLE)
    # The decision engine's data (CC BY-SA 4.0, see its SOURCES.md, which ships with it).
    shutil.copytree(ROOT / "LangPacks/ko-en", APP / "Contents/Resources/LangPacks/ko-en")
    # The licences that have to travel with the app.
    shutil.copy2(ROOT / "LICENSE", APP / "Contents/Resources/LICENSE")
    shutil.copy2(ROOT / "docs/THIRD_PARTY_NOTICES.md", APP / "Contents/Resources/THIRD_PARTY_NOTICES.md")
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


def check_release(app):
    """Nothing leaves this Mac before these hold."""
    executable = app / "Contents/MacOS" / EXECUTABLE
    chips = subprocess.run(["lipo", "-archs", str(executable)], check=True, capture_output=True, text=True).stdout.split()
    if set(chips) != {"arm64", "x86_64"}:
        raise SystemExit(f"not built for both chip types: {chips}")
    content = executable.read_bytes()
    for trace in ["typing-dev", "decisions-v1", "conversions-v4", "devTypingLog", "--probe"]:
        if trace.encode() in content:
            raise SystemExit(f"development code in the release build: {trace}")


def notarize(target, profile):
    """Hands the file to Apple, waits, and fails unless it was accepted."""
    result = subprocess.run(["xcrun", "notarytool", "submit", str(target), "--keychain-profile", profile,
                             "--wait", "--output-format", "json"], check=True, capture_output=True, text=True).stdout
    answer = json.loads(result)
    if answer.get("status") != "Accepted":
        raise SystemExit(f"notarisation: {answer.get('status')}; see: xcrun notarytool log {answer.get('id')}")


def staple(target):
    subprocess.run(["xcrun", "stapler", "staple", str(target)], check=True)
    subprocess.run(["xcrun", "stapler", "validate", str(target)], check=True)


def release(app, identity, profile):
    """The app is notarised and stapled before the image is made from it, so the copy a person
    drags out opens without asking Apple's servers; then the image itself (as clipboard-itda)."""
    check_release(app)
    shutil.rmtree(DIST, ignore_errors=True)
    DIST.mkdir(parents=True)
    archive = DIST / "app.zip"
    subprocess.run(["ditto", "-c", "-k", "--keepParent", str(app), str(archive)], check=True)
    notarize(archive, profile)
    archive.unlink()
    staple(app)
    staging = DIST / "image"
    staging.mkdir()
    subprocess.run(["ditto", str(app), str(staging / app.name)], check=True)
    (staging / "Applications").symlink_to("/Applications")
    dmg = DIST / f"keyboard-itda-{VERSION}.dmg"
    subprocess.run(["hdiutil", "create", "-volname", "keyboard-itda", "-srcfolder", str(staging),
                    "-fs", "HFS+", "-format", "UDZO", str(dmg)], check=True, stdout=subprocess.DEVNULL)
    shutil.rmtree(staging)
    subprocess.run(["codesign", "--force", "--sign", identity, "--timestamp", str(dmg)], check=True)
    notarize(dmg, profile)
    staple(dmg)
    subprocess.run(["spctl", "--assess", "--type", "execute", "--verbose=2", str(app)], check=True)
    subprocess.run(["spctl", "--assess", "--type", "open", "--context", "context:primary-signature",
                    "--verbose=2", str(dmg)], check=True)
    return dmg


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
    parser.add_argument("--dev-log", action="store_true",
                        help="include the development typing log (off until turned on in the app)")
    parser.add_argument("--release", action="store_true", help="make the notarised disk image people download")
    parser.add_argument("--notary-profile", help="notarytool keychain profile, for --release")
    args = parser.parse_args(argv)
    if args.release:
        if args.dev_log or args.install or args.open or not args.notary_profile:
            parser.error("--release needs --notary-profile, and goes without --dev-log, --install and --open")
        identity = args.sign_identity or developer_id_identity()
        print(release(build(identity, universal=True), identity, args.notary_profile))
        return
    app = build(args.sign_identity or developer_id_identity(), dev_log=args.dev_log)
    if args.install:
        app = install(app)
    if args.open:
        subprocess.run(["open", str(app)], check=True)
    print(app)


if __name__ == "__main__":
    main()

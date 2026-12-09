#!/bin/zsh
# Builds ~/Applications/itda-typer.app: a test helper that types real keys and reads the
# focused field (script format at the top of main.swift). The shell Claude runs in cannot
# post key events; this app holds Accessibility once granted, keyed to its signature.
#   open -W -a ~/Applications/itda-typer.app --args <script> <out>
set -euo pipefail
here=${0:A:h}; out=$(mktemp -d)
swiftc -O "$here/main.swift" -o "$out/itda-typer"
app="$out/itda-typer.app"; mkdir -p "$app/Contents/MacOS"; mv "$out/itda-typer" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.keyboarditda.typer</string>
<key>CFBundleName</key><string>itda-typer</string>
<key>CFBundleExecutable</key><string>itda-typer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
identity=$(security find-identity -v -p codesigning | grep -o '"Developer ID Application:[^"]*"' | head -1 | tr -d '"')
codesign --force --sign "$identity" --options runtime "$app"
rm -rf ~/Applications/itda-typer.app && ditto "$app" ~/Applications/itda-typer.app
echo ~/Applications/itda-typer.app

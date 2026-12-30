#!/bin/zsh
# Builds dist/Tasks.app. Needs only the Command Line Tools.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product Tasks
app=dist/Tasks.app
mkdir -p $app/Contents/MacOS $app/Contents/Resources .build/icon
[[ -f .build/icon/AppIcon.icns ]] || { swift scripts/icon.swift .build/icon/AppIcon.iconset; iconutil -c icns .build/icon/AppIcon.iconset -o .build/icon/AppIcon.icns; }
cp .build/icon/AppIcon.icns $app/Contents/Resources/
rm -f $app/Contents/MacOS/Tasks # a new file, so a running copy is not disturbed
cp .build/release/Tasks $app/Contents/MacOS/Tasks
cat > $app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Tasks</string>
<key>CFBundleIdentifier</key><string>io.github.erfan7135.tasks</string>
<key>CFBundleExecutable</key><string>Tasks</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - $app
echo "Built $PWD/$app"

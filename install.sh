#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
scripts/check-desktop.sh
swift build -c release -j 2
bin=$(swift build -c release --show-bin-path)
scripts/check-desktop.sh "$bin/Rhythm"
app="${RHYTHM_INSTALL_DIR:-/Applications}/Rhythm.app"
if [[ -L "$app" ]]; then exit 1; fi
if [[ -e "$app" ]]; then
  [[ "$(defaults read "$app/Contents/Info.plist" CFBundleIdentifier)" == "local.rhythm.daily" ]] || exit 1
  if pgrep -x Rhythm >/dev/null; then echo '请先保存并退出 Rhythm'; exit 1; fi
  backup="$HOME/Library/Application Support/Rhythm/AppBackups"
  mkdir -p "$backup"
  zip="$backup/Rhythm-$(date +%Y%m%d-%H%M%S)-$$.zip"
  ditto -c -k --keepParent "$app" "$zip"
  unzip -tq "$zip"
  echo "$zip"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Resources/Rhythm.icns "$app/Contents/Resources/RhythmTeal.icns"
install -m 644 scripts/calendar-labels.py "$app/Contents/Resources/calendar-labels.py"
install -m 644 Previews/Rhythm-Interactive.html "$app/Contents/Resources/Plan.html"
install -m 755 "$bin/Rhythm" "$app/Contents/MacOS/Rhythm"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>Rhythm</string>
<key>CFBundleExecutable</key><string>Rhythm</string>
<key>CFBundleIdentifier</key><string>local.rhythm.daily</string>
<key>CFBundleShortVersionString</key><string>0.4.4</string>
<key>CFBundleVersion</key><string>11</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleIconFile</key><string>RhythmTeal.icns</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>读取未来七天的日程，在卡片上建议任务。Rhythm 不会修改日历。</string>
<key>NSDownloadsFolderUsageDescription</key><string>读取 PhD 的 01 Daily，在你保存时写入对应周记。</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
scripts/check-desktop.sh "$app/Contents/MacOS/Rhythm"
touch "$app"
if [[ "$app" == /Applications/Rhythm.app ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
fi
echo "$app"

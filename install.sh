#!/bin/zsh
set -e
DIR="${0:A:h}"; cd "$DIR"
chmod +x watcher.sh uninstall.sh   # web uploads and some unzip tools drop the executable bit
# Both helpers are hidden, signed .app bundles. A bare binary with an embedded bundle ID makes
# macOS's permission system (TCC) check the enclosing folder instead. That folder is unsigned and
# changes with every photo, so camera access silently stops working after a while.
# camera helper
mkdir -p IntruderSnap.app/Contents/MacOS && cp Snap-Info.plist IntruderSnap.app/Contents/Info.plist
swiftc -O snap.swift -o IntruderSnap.app/Contents/MacOS/snap || { echo "Swift build failed. Fix Command Line Tools: sudo rm /Library/Developer/CommandLineTools/usr/include/swift/bridging.modulemap  (or reinstall CLT), then rerun."; exit 1; }
codesign -s - -f IntruderSnap.app
# location helper (Location Services also only prompts for apps)
mkdir -p IntruderLocate.app/Contents/MacOS && cp Locate-Info.plist IntruderLocate.app/Contents/Info.plist
swiftc -O locate.swift -o IntruderLocate.app/Contents/MacOS/locate
codesign -s - -f IntruderLocate.app
mkdir -p captures
[[ -f config.env ]] || echo "NTFY_TOPIC=intruder-$(openssl rand -hex 8)
COOLDOWN=20" > config.env
LA=~/Library/LaunchAgents; U=gui/$(id -u)

cat > $LA/com.privacy.intrudersnap.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.privacy.intrudersnap</string>
  <key>ProgramArguments</key><array><string>$DIR/IntruderSnap.app/Contents/MacOS/snap</string><string>$DIR/captures/latest.jpg</string></array>
  <key>RunAtLoad</key><false/>
  <key>StandardErrorPath</key><string>$DIR/snap.err</string>
</dict></plist>
P

cat > $LA/com.privacy.intruderwatch.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.privacy.intruderwatch</string>
  <key>ProgramArguments</key><array><string>$DIR/watcher.sh</string></array>
  <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>$DIR/watcher.err</string>
</dict></plist>
P

for j in intrudersnap intruderwatch; do
  launchctl bootout $U $LA/com.privacy.$j.plist 2>/dev/null || true
  launchctl bootstrap $U $LA/com.privacy.$j.plist
done
echo "Installed. ntfy topic:"; grep NTFY_TOPIC config.env
echo "Taking a test photo now — click Allow if macOS asks for camera access."
launchctl kickstart $U/com.privacy.intrudersnap
echo "Asking for Location access too (needed for the Wi-Fi name and map link). Click Allow."
open -g IntruderLocate.app --args "$DIR/captures/latest-location.txt"

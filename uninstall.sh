#!/bin/zsh
for j in intruderwatch intrudersnap; do
  launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.privacy.$j.plist 2>/dev/null
  rm -f ~/Library/LaunchAgents/com.privacy.$j.plist
done
echo Removed.

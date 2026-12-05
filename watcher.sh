#!/bin/zsh
# Watches for wrong passwords at the lock screen, snaps a photo, gathers location clues,
# and pushes everything to your phone via ntfy.  Run with --test to send one test alert.
DIR="${0:A:h}"
source "$DIR/config.env"
mkdir -p "$DIR/captures"
SNAP_JOB="gui/$(id -u)/com.privacy.intrudersnap"
last=0

# ntfy headers must be ASCII; RFC 2047 lets us send UTF-8 and newlines
enc() { print -rn -- "=?UTF-8?B?$(print -rn -- "$1" | base64)?=" }
jget() { print -r -- "$1" | plutil -extract "$2" raw -o - - 2>/dev/null }

alert() {
  local label="$1" C="$DIR/captures"
  local stamp=$(date +%Y%m%d-%H%M%S) when=$(date '+%H:%M:%S')
  local img="$C/$stamp.jpg" locf="$C/$stamp-location.txt"
  rm -f "$C/latest.jpg" "$C/latest-location.txt"

  # start everything in parallel: photo (own launchd job, camera permission),
  # GPS/Wi-Fi (opened as an app, which is the only way macOS reveals the Wi-Fi name), public IP info
  launchctl kickstart -k "$SNAP_JOB" 2>>"$DIR/watcher.log"
  open -g -n "$DIR/IntruderLocate.app" --args "$C/latest-location.txt" 2>>"$DIR/watcher.log"
  local ipjson=$(curl -s -m 8 https://ipinfo.io/json)

  for i in {1..40}; do [[ -s "$C/latest.jpg" && -f "$C/latest-location.txt" ]] && break; sleep 0.5; done
  sleep 0.5
  [[ -s "$C/latest.jpg" ]] && mv "$C/latest.jpg" "$img"
  [[ -f "$C/latest-location.txt" ]] && mv "$C/latest-location.txt" "$locf"

  local lat lon acc ssid
  if [[ -f "$locf" ]]; then
    lat=$(sed -n 's/^lat=//p' "$locf"); lon=$(sed -n 's/^lon=//p' "$locf")
    acc=$(sed -n 's/^acc=//p' "$locf"); ssid=$(sed -n 's/^ssid=//p' "$locf")
  fi
  local ip=$(jget "$ipjson" ip) city=$(jget "$ipjson" city) region=$(jget "$ipjson" region)
  local country=$(jget "$ipjson" country) org=$(jget "$ipjson" org) iploc=$(jget "$ipjson" loc)

  local msg="${label}Wrong password on $(scutil --get ComputerName) at $when"
  [[ -n "$ssid" ]] && msg+=$'\n'"Wi-Fi: $ssid"
  local map=""
  if [[ -n "$lat" ]]; then
    map="https://maps.google.com/?q=$lat,$lon"
    msg+=$'\n'"Location: within ${acc} m (tap to open map)"
  elif [[ -n "$iploc" ]]; then
    map="https://maps.google.com/?q=$iploc"
    msg+=$'\n'"Location: approximate, from IP (tap to open map)"
  fi
  [[ -n "$ip" ]] && msg+=$'\n'"IP: $ip, $city, $region, $country (${org#AS* })"
  if [[ ! -f "$img" ]]; then
    local cam=$(grep "camera auth status" "$DIR/snap.err" 2>/dev/null | tail -1 | grep -o "[0-9]*$")
    if [[ "$cam" != 3 ]]; then msg+=$'\n'"(no photo: macOS reset camera permission. Unlock the Mac and click Allow)"
    else msg+=$'\n'"(no photo captured)"; fi
  fi
  { echo "$(date) ALERT: ${msg//$'\n'/ | }"; [[ -n "$map" ]] && echo "  map: $map"; } >> "$DIR/watcher.log"

  local -a hdr=(-H "Title: $(enc "Intruder alert")" -H "Priority: urgent" -H "Tags: rotating_light"
                -H "Message: $(enc "$msg")")
  [[ -n "$map" ]] && hdr+=(-H "Click: $map")
  if [[ -f "$img" ]]; then
    curl -s "${hdr[@]}" -H "Filename: intruder.jpg" -T "$img" "https://ntfy.sh/$NTFY_TOPIC" >/dev/null
  else
    curl -s "${hdr[@]}" -d "" "https://ntfy.sh/$NTFY_TOPIC" >/dev/null
  fi
}

if [[ "$1" == "--test" ]]; then alert "[TEST] "; exit; fi

# Only loginwindow's own lock-screen rejection. opendirectoryd also logs "Authentication failed"
# automatically on every lock and unlock, which would photograph the owner instead.
/usr/bin/log stream --style compact --predicate 'process == "loginwindow" AND eventMessage CONTAINS "INCORRECT password"' |
while read -r line; do
  [[ "$line" == Filtering* || "$line" == Timestamp* ]] && continue
  now=$(date +%s)
  (( now - last < ${COOLDOWN:-20} )) && continue   # one alert per burst of attempts
  last=$now
  echo "$(date) TRIGGER: $line" >> "$DIR/watcher.log"
  alert "" &
done

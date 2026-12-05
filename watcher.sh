#!/bin/zsh
# Watches for wrong passwords at the lock screen, snaps a photo, gathers location clues,
# and pushes everything to your phone via ntfy.
#
# Works offline: every alert is first saved to captures/pending/, then sent. If the Mac has no
# internet, the photo is still taken at the moment of the attempt, and a background loop sends
# the queued alert as soon as the Mac is back online, adding where the Mac is *now*.
#
#   ./watcher.sh --test           send one test alert
#   NTFY_SERVER=http://127.0.0.1:9 ./watcher.sh --test    simulate being offline (alert stays queued)
DIR="${0:A:h}"
source "$DIR/config.env"
C="$DIR/captures"; Q="$C/pending"
mkdir -p "$Q"
SERVER="${NTFY_SERVER:-https://ntfy.sh}"
SNAP_JOB="gui/$(id -u)/com.privacy.intrudersnap"
RETRY_EVERY=20     # seconds between delivery attempts while alerts are queued
DELAYED_AFTER=90   # an alert sent this many seconds after the attempt is marked as delayed
last=0

# ntfy headers must be ASCII; RFC 2047 lets us send UTF-8 and newlines
enc() { print -rn -- "=?UTF-8?B?$(print -rn -- "$1" | base64)?=" }
jget() { print -r -- "$1" | plutil -extract "$2" raw -o - - 2>/dev/null }
field() { [[ -f "$1" ]] && sed -n "s/^$2=//p" "$1" }
logmsg() { echo "$(date) $*" >> "$DIR/watcher.log" }

# GPS + Wi-Fi name. Opened as an app because that's the only way macOS reveals the Wi-Fi name.
# Waits up to $2 half-seconds for the helper's output file.
locate_into() {
  rm -f "$1"
  open -g -n "$DIR/IntruderLocate.app" --args "$1" 2>>"$DIR/watcher.log"
  for i in {1..${2:-24}}; do [[ -f "$1" ]] && return; sleep 0.5; done
}

# Take the photo and location now, and queue the alert. Needs no internet.
capture() {
  local label="$1" stamp=$(date +%Y%m%d-%H%M%S) epoch=$(date +%s)
  rm -f "$C/latest.jpg"
  launchctl kickstart -k "$SNAP_JOB" 2>>"$DIR/watcher.log"   # camera runs as its own launchd job
  locate_into "$C/$stamp-location.txt" 40 &
  for i in {1..40}; do [[ -s "$C/latest.jpg" ]] && break; sleep 0.5; done
  sleep 0.5
  [[ -s "$C/latest.jpg" ]] && mv "$C/latest.jpg" "$C/$stamp.jpg"
  wait
  local cam=$(grep "camera auth status" "$DIR/snap.err" 2>/dev/null | tail -1 | grep -o "[0-9]*$")
  printf 'epoch=%s\nlabel=%s\ncam=%s\n' "$epoch" "$label" "$cam" > "$Q/$stamp.job"
  logmsg "CAPTURED $stamp (photo: $([[ -f $C/$stamp.jpg ]] && echo yes || echo no))"
  flush
}

# Build and send one queued alert. Returns non-zero if it couldn't be delivered.
send() {
  local job="$1" stamp="${${1:t}%.job}"
  local epoch=$(field "$job" epoch) label=$(field "$job" label) cam=$(field "$job" cam)
  local img="$C/$stamp.jpg" locf="$C/$stamp-location.txt"
  local delayed=$(( $(date +%s) - epoch > DELAYED_AFTER ))
  local when=$(date -r "$epoch" '+%H:%M:%S')
  [[ $(date -r "$epoch" +%F) != $(date +%F) ]] && when=$(date -r "$epoch" '+%d %b, %H:%M:%S')

  local ssid=$(field "$locf" ssid) lat=$(field "$locf" lat) lon=$(field "$locf" lon) acc=$(field "$locf" acc)
  local ipjson=$(curl -s -m 8 https://ipinfo.io/json)
  local ip=$(jget "$ipjson" ip) city=$(jget "$ipjson" city) region=$(jget "$ipjson" region)
  local country=$(jget "$ipjson" country) org=$(jget "$ipjson" org) iploc=$(jget "$ipjson" loc)

  # Message lines; maplink = index of the line the tap-to-open map belongs to.
  # Map priority: where the Mac is now (delayed alerts) > where it was at the attempt > IP estimate.
  local -a L=("${label}Wrong password on $(scutil --get ComputerName) at $when")
  local map="" maplink=0
  [[ -n "$ssid" ]] && L+=("Wi-Fi: $ssid")
  if [[ -n "$lat" ]]; then
    L+=("Location: within ${acc} m"); map="https://maps.google.com/?q=$lat,$lon"; maplink=${#L}
  fi
  if (( delayed )); then
    # The Mac was offline. Also say where it is now: for a stolen laptop that matters most.
    local nowf="$C/$stamp-location-now.txt"
    locate_into "$nowf" 24
    local nssid=$(field "$nowf" ssid) nlat=$(field "$nowf" lat) nlon=$(field "$nowf" lon) nacc=$(field "$nowf" acc)
    L+=("Sent late: the Mac was offline until $(date '+%H:%M').")
    [[ -n "$nssid" ]] && L+=("Wi-Fi now: $nssid")
    if [[ -n "$nlat" ]]; then
      L+=("Location now: within ${nacc} m"); map="https://maps.google.com/?q=$nlat,$nlon"; maplink=${#L}
    fi
    [[ -n "$ip" ]] && L+=("IP now: $ip, $city, $region, $country (${org#AS* })")
  else
    [[ -n "$ip" ]] && L+=("IP: $ip, $city, $region, $country (${org#AS* })")
  fi
  if [[ -z "$map" && -n "$iploc" ]]; then
    L+=("Location: approximate, from IP"); map="https://maps.google.com/?q=$iploc"; maplink=${#L}
  fi
  (( maplink )) && L[$maplink]+=" (tap to open map)"
  if [[ ! -f "$img" ]]; then
    if [[ "$cam" != 3 ]]; then L+=("(no photo: macOS reset camera permission. Unlock the Mac and click Allow)")
    else L+=("(no photo captured)"); fi
  fi
  local msg="${(pj:\n:)L}"

  local title="Intruder alert"; (( delayed )) && title="Intruder alert (delayed)"
  local -a hdr=(-H "Title: $(enc "$title")" -H "Priority: urgent" -H "Tags: rotating_light"
                -H "Message: $(enc "$msg")")
  [[ -n "$map" ]] && hdr+=(-H "Click: $map")
  local rc
  if [[ -f "$img" ]]; then
    curl -sf -m 60 "${hdr[@]}" -H "Filename: intruder.jpg" -T "$img" "$SERVER/$NTFY_TOPIC" >/dev/null; rc=$?
  else
    curl -sf -m 60 "${hdr[@]}" -d "" "$SERVER/$NTFY_TOPIC" >/dev/null; rc=$?
  fi
  if (( rc == 0 )); then
    rm -f "$job"
    logmsg "SENT $stamp: ${msg//$'\n'/ | }"; [[ -n "$map" ]] && logmsg "  map: $map"
  else
    logmsg "SEND FAILED $stamp (curl exit $rc), kept in queue"
  fi
  return $rc
}

# Send every queued alert, oldest first. Only one sender runs at a time.
flush() {
  local -a jobs=("$Q"/*.job(N))
  (( ${#jobs} )) || return 0
  if ! mkdir "$Q/.lock" 2>/dev/null; then
    [[ -n $(find "$Q/.lock" -maxdepth 0 -mmin +5 2>/dev/null) ]] || return 0   # busy
    rm -rf "$Q/.lock"; mkdir "$Q/.lock" 2>/dev/null || return 0               # stale lock
  fi
  if curl -s -m 5 -o /dev/null "$SERVER/v1/health"; then   # online?
    for j in "${jobs[@]}"; do send "$j" || break; done
  fi
  rm -rf "$Q/.lock"
}

if [[ "$1" == "--test" ]]; then capture "[TEST] "; exit; fi

# Startup: nothing else is sending yet, so clear any lock left by a killed run, then retry
# queued alerts (including ones from before a restart) every $RETRY_EVERY seconds.
rm -rf "$Q/.lock"
{ while true; do flush; sleep $RETRY_EVERY; done } &

# Only loginwindow's own lock-screen rejection. opendirectoryd also logs "Authentication failed"
# automatically on every lock and unlock, which would photograph the owner instead.
/usr/bin/log stream --style compact --predicate 'process == "loginwindow" AND eventMessage CONTAINS "INCORRECT password"' |
while read -r line; do
  [[ "$line" == Filtering* || "$line" == Timestamp* ]] && continue
  now=$(date +%s)
  (( now - last < ${COOLDOWN:-20} )) && continue   # one alert per burst of attempts
  last=$now
  logmsg "TRIGGER: $line"
  capture "" &
done

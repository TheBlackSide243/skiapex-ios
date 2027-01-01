#!/usr/bin/env bash
# Screenshots taken in the iOS Simulator with made-up ski days: for the README, or for the
# App Store. Needs the Xcode project generated (xcodegen generate).
# Usage: scripts/screenshots.sh <out dir>
#
# STORE=1: the pictures for the App Store. Each screen in Italian and in English, in
# <out dir>/it and <out dir>/en, as JPEG (the store takes no transparency), on an iPhone of
# the size the store asks for, with SnowitPass left out as in the build that goes there; and
# the app on an Apple Watch, with a made-up day under way. Inside the app and on the watch it
# is ten in the morning, whatever the hour of the machine that takes the pictures.
set -euo pipefail

OUT="${1:-screenshots}"
BUNDLE=com.local.skiapex
mkdir -p "$OUT"

xcodebuild -project SkiApex.xcodeproj -scheme SkiApex -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/sim CODE_SIGNING_ALLOWED=NO build 2>&1 | tail -3
APP="build/sim/Build/Products/Debug-iphonesimulator/SkiApex.app"
test -d "$APP"

# The newest runtime's device (of iOS or of watchOS) whose name matches the first pattern that
# finds one.
pick() {
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
system, pats = sys.argv[1], sys.argv[2:]
data = json.load(sys.stdin)["devices"]
def ver(rt):
    m = re.search(system + r"-(\d+)-(\d+)", rt)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
runtimes = sorted((rt for rt in data if system + "-" in rt), key=ver, reverse=True)
for p in pats:
    for rt in runtimes:
        for d in data[rt]:
            if re.search(p, d["name"]):
                print(d["udid"], d["name"], sep="|")
                sys.exit(0)
sys.exit(1)
' "$@"
}

# The screens of a list in one language, each in its own picture.
shoot() {  # language, locale, folder, screens, more arguments for the app
  local lang="$1" locale="$2" dir="$3" screens="$4" more="$5" s tries
  mkdir -p "$dir"
  for s in $screens; do
    xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null || true
    tries=0
    until xcrun simctl launch "$udid" "$BUNDLE" -demo -screen "$s" $more -AppleLanguages "($lang)" -AppleLocale "$locale" >/dev/null; do
      tries=$((tries + 1)); [ $tries -ge 4 ] && { echo "   $s: the app did not open"; continue 2; }
      sleep 15
    done
    # The map needs a moment to download its tiles.
    sleep 24
    xcrun simctl io "$udid" screenshot --type=png "$dir/iphone-$s.png" >/dev/null
    echo "   $dir/iphone-$s.png"
  done
}

if [ -n "${STORE:-}" ]; then
  # The hours the app shows come from the clock of this machine: a meeting point at four in
  # the night under a status bar that says 9:41. So the simulators and the app are told a
  # time zone in which it is ten in the morning now (Etc/GMT-6 is six hours ahead of UTC).
  hour=$((10#$(date -u +%H)))
  ahead=$(( (10 - hour + 24) % 24 ))
  if [ "$ahead" -le 14 ]; then zone="Etc/GMT-$ahead"; else zone="Etc/GMT+$((24 - ahead))"; fi
  export SIMCTL_CHILD_TZ="$zone"
  echo "== the clock of the pictures: $zone"
fi

found="$(pick iOS '^iPhone \d+ Pro$' '^iPhone \d+$' 'iPhone')"
udid="${found%%|*}"
echo "== ${found#*|} ($udid)"
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl ui "$udid" appearance dark || true
xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
  --cellularMode active --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$udid" "$APP"

# One launch thrown away: on a simulator just booted the app is slow to come up, and the first
# picture of a run was taken with the map alone, before the sheet was over it.
xcrun simctl launch "$udid" "$BUNDLE" -demo -screen ready -AppleLanguages "(${LANG_CODE:-it})" -AppleLocale "${LOCALE_CODE:-it_IT}" >/dev/null 2>&1 || true
sleep 45

if [ -n "${STORE:-}" ]; then
  LIST="${SCREENS:-live day run explore resort friends stats share}"
  shoot it it_IT "$OUT/it" "$LIST" "-snowit off ${ARGS:-}"
  shoot en en_GB "$OUT/en" "$LIST" "-snowit off ${ARGS:-}"
else
  shoot "${LANG_CODE:-it}" "${LOCALE_CODE:-it_IT}" "$OUT" \
    "${SCREENS:-ready live days day timeline run replay share manual stats heat guide explore friends settings empty}" "${ARGS:-}"
fi
xcrun simctl shutdown "$udid" || true

if [ -n "${STORE:-}" ]; then
  # The app on the Apple Watch: of a size the store takes (a 46 mm Series, or an Ultra).
  WAPP="build/sim/Build/Products/Debug-watchsimulator/SkiApexWatch.app"
  [ -d "$WAPP" ] || WAPP="$APP/Watch/SkiApexWatch.app"
  if wfound="$(pick watchOS 'Apple Watch Series \d+ \(46mm\)' 'Apple Watch Ultra')" && [ -d "$WAPP" ]; then
    wudid="${wfound%%|*}"
    echo "== ${wfound#*|} ($wudid)"
    xcrun simctl boot "$wudid" 2>/dev/null || true
    xcrun simctl bootstatus "$wudid" -b >/dev/null
    # The watch has no status bar to override: its clock follows the time zone given above.
    if xcrun simctl install "$wudid" "$WAPP"; then
      for pair in "it it_IT" "en en_GB"; do
        set -- $pair
        xcrun simctl terminate "$wudid" "$BUNDLE.watchkitapp" 2>/dev/null || true
        xcrun simctl launch "$wudid" "$BUNDLE.watchkitapp" -demo -AppleLanguages "($1)" -AppleLocale "$2" >/dev/null || { echo "   watch $1: the app did not open"; continue; }
        sleep 25
        xcrun simctl io "$wudid" screenshot --type=png "$OUT/$1/watch-now.png" >/dev/null
        echo "   $OUT/$1/watch-now.png"
      done
    else
      echo "::warning::The Apple Watch app could not be installed on the simulator"
    fi
    xcrun simctl shutdown "$wudid" || true
  else
    echo "::warning::No Apple Watch of a size the store takes, or no Apple Watch app built"
  fi
  # JPEG, which has no transparency, and the sizes said: the store takes only some.
  for f in "$OUT"/it/*.png "$OUT"/en/*.png; do
    [ -f "$f" ] || continue
    sips -s format jpeg -s formatOptions 92 "$f" --out "${f%.png}.jpg" >/dev/null
    rm "$f"
    echo "   ${f%.png}.jpg $(sips -g pixelWidth -g pixelHeight "${f%.png}.jpg" | awk '/pixel/ {printf "%s ", $2}')"
  done
fi

# Crash reports of the app from the simulator, if any.
mkdir -p "$OUT/crashes"
find "$HOME/Library/Logs/DiagnosticReports" -iname 'SkiApex*' -newer "$APP" -exec cp {} "$OUT/crashes/" \; 2>/dev/null || true
ls -la "$OUT" "$OUT/crashes"

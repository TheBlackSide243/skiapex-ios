#!/usr/bin/env bash
# What a built app has inside before it goes anywhere: the files that say what each of its
# parts collects (Apple refuses an upload without them), and the tariffs of Snowit only in a
# build that names SnowitPass.
# Usage: scripts/check_app.sh <SkiApex.app> <YES or NO: whether the build names SnowitPass>
set -euo pipefail

APP="$1"
SNOWIT="${2:-YES}"
bad=0

for part in "" "PlugIns/SkiApexLive.appex/" "Watch/SkiApexWatch.app/"; do
  file="$APP/${part}PrivacyInfo.xcprivacy"
  if [ ! -f "$file" ]; then
    echo "::error::No PrivacyInfo.xcprivacy in SkiApex.app/$part"
    bad=1
  elif ! plutil -lint "$file" >/dev/null; then
    echo "::error::SkiApex.app/${part}PrivacyInfo.xcprivacy is not a property list"
    bad=1
  fi
done

# Only for the iPhone ([1]). A build that says iPad too ([1,2]) makes the App Store ask for iPad
# screenshots, and an app that went out for the iPad can never leave it.
for part in "" "PlugIns/SkiApexLive.appex/"; do
  families="$(plutil -extract UIDeviceFamily json -o - "$APP/${part}Info.plist" 2>/dev/null | tr -d ' \n' || true)"
  if [ "$families" != "[1]" ]; then
    echo "::error::SkiApex.app/$part is built for the device families '$families', not for the iPhone alone ([1])"
    bad=1
  fi
done

said="$(/usr/libexec/PlistBuddy -c 'Print :SnowitTariffs' "$APP/Info.plist" 2>/dev/null || true)"
if [ "$said" != "$SNOWIT" ]; then
  echo "::error::SnowitTariffs is '$said' in the app, and the build asked for '$SNOWIT'"
  bad=1
fi
if [ "$SNOWIT" != "YES" ] && [ -f "$APP/snowit.json" ]; then
  echo "::error::The tariffs of Snowit are inside a build that does not name SnowitPass"
  bad=1
fi
if [ "$SNOWIT" = "YES" ] && [ ! -f "$APP/snowit.json" ]; then
  echo "::error::The tariffs of Snowit are not inside a build that names SnowitPass"
  bad=1
fi

[ "$bad" = 0 ] && echo "The app has its privacy files (app, widget, watch); it is for the iPhone alone; SnowitPass named: $SNOWIT"
exit "$bad"

#!/usr/bin/env bash
# Installiert die verkleinerte Release-Fassung auf dem laufenden Emulator, öffnet die Demo und startet neu.
set -euo pipefail

apk=${1:?Pfad zur APK fehlt}
package=io.github.phil1998n.raidboard.preview
dump=$(mktemp)

wait_for() {
  for _ in $(seq 1 30); do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
    adb shell cat /sdcard/ui.xml >"$dump" 2>/dev/null || true
    grep -q "$1" "$dump" && return 0
    sleep 1
  done
  echo "Nicht gefunden: $1" >&2
  cat "$dump" >&2
  adb logcat -d -b crash >&2
  return 1
}

# Android 8 meldet hier manchmal einen Fehler. Das Protokoll wird unten ohnehin nach dem Paket gefiltert.
adb logcat -c || true
# Der langsame Emulator meldet gern "System UI isn't responding" und verdeckt damit die App. Abstürze prüft das Ende.
adb shell settings put global hide_error_dialogs 1
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null
adb install -r "$apk"
adb shell am start -W -n "$package/io.github.phil1998n.raidboard.MainActivity"
wait_for "Try the demo"
bounds=$(grep -oE 'text="Try the demo[^"]*"[^>]*bounds="[^"]*"' "$dump" | head -1 | grep -oE '[0-9]+' | tail -4 | xargs)
read -r left top right bottom <<<"$bounds"
adb shell input tap $(((left + right) / 2)) $(((top + bottom) / 2))
wait_for "Demo-Tower"
adb exec-out screencap -p >smoke-release.png

# Die Auswahl muss einen Neustart überleben, das prüft auch die gespeicherte Datei.
adb shell am force-stop "$package"
adb shell am start -W -n "$package/io.github.phil1998n.raidboard.MainActivity"
wait_for "Demo-Tower"

if adb logcat -d -b crash | grep -q "$package"; then
  adb logcat -d -b crash >&2
  exit 1
fi
echo "Release-Fassung läuft."

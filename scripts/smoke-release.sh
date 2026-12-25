#!/usr/bin/env bash
# Installiert die verkleinerte Release-Fassung auf dem laufenden Emulator, öffnet die Demo, startet neu und richtet
# danach einen nachgestellten Server ein. Nur so fällt auf, wenn das Verkleinern den Netzwerkcode beschädigt.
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

# Stürzt die App beim Start ab, kehrt "am start -W" auf Android 8 nie zurück. Den Absturz meldet dann wait_for.
start_app() {
  timeout 60 adb shell am start -W -n "$package/io.github.phil1998n.raidboard.MainActivity" || true
}

# Tippt auf das erste Element, dessen Text, Beschreibung oder Klasse so beginnt.
tap() {
  wait_for "=\"$1"
  local bounds left top right bottom
  bounds=$(grep -oE "(text|content-desc|class)=\"$1[^>]*bounds=\"[^\"]*\"" "$dump" | head -1 | grep -oE '[0-9]+' | tail -4 | xargs)
  read -r left top right bottom <<<"$bounds"
  adb shell input tap $(((left + right) / 2)) $(((top + bottom) / 2))
}

# Fürs Protokoll, die Bilder liegen nur in den Artefakten.
show_texts() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/ui.xml >"$dump" 2>/dev/null || true
  echo "$1:"
  grep -oE '(text|content-desc)="[^"]+"' "$dump" | sort -u || true
}

# Startbildschirme legen neue Widgets oft auf eine eigene Seite rechts daneben.
find_on_home() {
  for _ in 1 2 3; do
    for _ in $(seq 1 6); do
      adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
      adb shell cat /sdcard/ui.xml >"$dump" 2>/dev/null || true
      grep -q "$1" "$dump" && return 0
      sleep 1
    done
    adb shell input swipe 950 1200 100 1200 200
  done
  wait_for "$1"
}

# Tippt in das Eingabefeld und schickt ab. Vorher muss alles angekommen sein, die App darf keine Zeichen verlieren.
# Der langsame Emulator verschluckt selten das erste Zeichen, solange die Tastatur noch aufgeht. Deshalb erst tippen,
# wenn das Feld den Fokus hat, und genau ein zweiter Versuch. Verliert die App selbst Zeichen, scheitert auch der.
enter() {
  wait_for 'class="android.widget.EditText"[^>]* focused="true"'
  sleep 1
  adb shell input text "$1"
  if ! wait_for "=\"$1\"" 2>/dev/null; then
    echo "Eingabe unvollständig, zweiter Versuch: $1" >&2
    # shellcheck disable=SC2046
    adb shell input keyevent KEYCODE_MOVE_END $(printf 'KEYCODE_DEL %.0s' $(seq 1 60))
    sleep 1
    adb shell input text "$1"
    wait_for "=\"$1\""
  fi
  adb shell input keyevent KEYCODE_ENTER
}

# Android 8 meldet hier manchmal einen Fehler. Das Protokoll wird unten ohnehin nach dem Paket gefiltert.
adb logcat -c || true
# Der langsame Emulator meldet gern "System UI isn't responding" und verdeckt damit die App. Abstürze prüft das Ende.
adb shell settings put global hide_error_dialogs 1
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null
adb install -r "$apk"
start_app
wait_for "Try the demo"
tap "Try the demo"
wait_for "Demo-Tower"
adb exec-out screencap -p >smoke-release.png
# Das Widget läuft im Startbildschirm, also in einer fremden App. Nur dort zeigt sich, ob Layouts und Schriften ankommen.
tap "Settings"
wait_for "=\"App lock"
# Benachrichtigungen. Vor Android 13 gibt es die Berechtigung nicht.
adb shell pm grant "$package" android.permission.POST_NOTIFICATIONS 2>/dev/null || true
tap "Phone notifications"
tap "Send a test notification"
sleep 2
adb shell dumpsys notification --noredact | grep -q "Notifications from Raidboard arrive" || { echo "Testmeldung fehlt" >&2; exit 1; }
adb shell input keyevent KEYCODE_BACK
# Das Umstellen erstellt die Seite neu, sie muss danach wieder da sein.
tap "Theme"
tap "Dark"
sleep 2
wait_for "=\"Theme"
wait_for "=\"Dark"
adb exec-out screencap -p >smoke-dark.png
adb shell input swipe 540 1800 540 500 300
wait_for "Home screen widget"
tap "Home screen widget"
# "Add automatically" oder "Add to home screen", aber nicht "Add address for away" aus der App.
wait_for "=\"[Aa][Dd][Dd] [AaTt][UuOo]"
# Auf Android 8 heißt die Überschrift "Add to Home screen", und erst darunter steht der Knopf "ADD AUTOMATICALLY".
if grep -q '="[Aa][Dd][Dd] [Aa][Uu]' "$dump"; then tap "[Aa][Dd][Dd] [Aa][Uu]"; else tap "[Aa][Dd][Dd] [Tt][Oo]"; fi
sleep 2
show_texts "Nach dem Hinzufügen"
# Darf der Startbildschirm Widgets nicht selbst einbinden, fragt Android noch einmal nach.
if grep -qi 'text="create"' "$dump"; then tap "[Cc][Rr][Ee][Aa][Tt][Ee]\""; sleep 2; fi
adb shell input keyevent KEYCODE_HOME
# Schmale Größen schreiben 46° statt 46 °C. Die Temperatur kommt erst mit dem ersten Abruf im Hintergrund.
find_on_home "46 \?°"
show_texts "Widget"
sleep 2
adb exec-out screencap -p >smoke-widget.png
tap "Demo-Tower"
# Die App öffnet sich dort, wo sie verlassen wurde.
wait_for "=\"Home screen widget"
adb shell input keyevent KEYCODE_BACK
wait_for "Free in the array"
# Das Terminal lädt nativen Code, der Klassen der App beim Namen sucht.
tap "Manage"
tap "Terminal"
wait_for "=\"Esc"
adb exec-out screencap -p >smoke-terminal.png

# Die Auswahl muss einen Neustart überleben, das prüft auch die gespeicherte Datei.
adb shell am force-stop "$package"
start_app
wait_for "Demo-Tower"

port_file=$(mktemp -u)
SMOKE_SERVER=$port_file ./gradlew :app:testDebugUnitTest --tests '*SmokeServer*' --rerun --console=plain >smoke-server.log 2>&1 &
server=$!
trap 'rm -f "$port_file"; wait "$server" || true' EXIT
for _ in $(seq 1 240); do
  [ -s "$port_file" ] && break
  sleep 1
done
[ -s "$port_file" ] || { tail -40 smoke-server.log >&2; exit 1; }

adb shell pm clear "$package"
start_app
tap "Connect server"
tap "android.widget.EditText"
read -r api_port ssh_port <"$port_file"
# 10.0.2.2 ist aus Sicht des Emulators der Rechner, auf dem er läuft.
enter "http://10.0.2.2:$api_port"
tap "Connect anyway"
tap "Paste an API key instead"
tap "android.widget.EditText"
adb shell input text "secret-key"
adb shell input keyevent KEYCODE_ENTER
wait_for "Tower"
tap "Containers"
# Kommt über den WebSocket, alles andere über einfache Abfragen.
wait_for "7\.5"
adb exec-out screencap -p >smoke-server.png
# SSH: Auf Port 22 antwortet nichts, deshalb fragt die App nach dem Port. JSch lädt seine Verfahren über Klassennamen.
tap "Manage"
tap "Terminal"
wait_for "=\"SSH port"
tap "android.widget.EditText"
adb shell input keyevent KEYCODE_MOVE_END KEYCODE_DEL KEYCODE_DEL
enter "$ssh_port"
tap "Fingerprint matches"
wait_for "=\"Sign in over SSH"
tap "android.widget.EditText"
adb shell input text "rootpass"
adb shell input keyevent KEYCODE_ENTER
wait_for "=\"Esc"
# Dateien über dieselbe Verbindung. Der Rechner hat dafür in emulator.yml eine Freigabe bekommen.
if [ -d /mnt/user/media ]; then
  # Der erste Druck schließt oft nur die Tastatur.
  for _ in 1 2 3; do
    adb shell input keyevent KEYCODE_BACK
    sleep 2
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
    adb shell cat /sdcard/ui.xml >"$dump" 2>/dev/null || true
    grep -q '="Files' "$dump" && break
  done
  tap "Files"
  wait_for "=\"Sign in over SSH"
  tap "android.widget.EditText"
  adb shell input text "rootpass"
  adb shell input keyevent KEYCODE_ENTER
  tap "media"
  tap "hello.txt"
  wait_for "Raidboard-Probe"
  adb exec-out screencap -p >smoke-files.png
fi

if adb logcat -d -b crash | grep -q "$package"; then
  adb logcat -d -b crash >&2
  exit 1
fi
echo "Release-Fassung läuft."

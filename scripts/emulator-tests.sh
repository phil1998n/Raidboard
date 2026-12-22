#!/usr/bin/env bash
# Läuft auf dem gestarteten Emulator: erst die Tests auf dem Gerät, danach immer auch die verkleinerte Fassung.
set -uo pipefail
status=0

./gradlew connectedDebugAndroidTest --console=plain || {
  status=1
  # Der Bericht liegt nur im Artefakt, die Fehler gehören aber lesbar ins Protokoll.
  find app/build/outputs/androidTest-results -name '*.xml' -exec python3 scripts/print-test-failures.py {} +
  adb logcat -d -b crash | tail -80
}
./scripts/smoke-release.sh "$1" || status=1
exit $status

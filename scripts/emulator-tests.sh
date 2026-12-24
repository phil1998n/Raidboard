#!/usr/bin/env bash
# Läuft auf dem gestarteten Emulator: erst die Tests auf dem Gerät, danach immer auch die verkleinerte Fassung.
set -uo pipefail
status=0

# Der Emulator meldet sich manchmal fertig, während Android seine Dienste gerade noch einmal startet.
services_ready() {
  for service in package activity settings window; do
    adb shell service check "$service" | grep -q ": found" || return 1
  done
}
ready=0
for _ in $(seq 1 60); do
  if services_ready; then ready=$((ready + 1)); else ready=0; fi
  [ "$ready" -ge 3 ] && break
  sleep 5
done
[ "$ready" -ge 3 ] || { echo "Android startet nicht vollständig." >&2; adb logcat -d -b crash | tail -80; exit 1; }

results=app/build/outputs/androidTest-results
rm -rf "$results"
timeout -k 30 900 ./gradlew connectedDebugAndroidTest --console=plain || {
  status=1
  adb logcat -d -b crash | tail -80
  adb logcat -d -s DeviceTest | tail -600
}
# Gradle meldet auch dann Erfolg, wenn sich die App nicht installieren ließ und kein einziger Test lief.
count=$(find "$results" -name 'TEST-*.xml' -exec grep -ohE '<testcase ' {} + | wc -l)
echo "Tests auf dem Gerät: $count"
# Der Bericht liegt nur im Artefakt. Im Protokoll muss stehen, was scheiterte und was dieses Gerät übersprang.
find "$results" -name 'TEST-*.xml' -exec python3 scripts/print-test-failures.py {} +
[ "$count" -gt 0 ] || status=1
./scripts/smoke-release.sh "$1" || status=1
exit $status

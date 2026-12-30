"""Run one local simulator regression at a time without launching Simulator.app."""
import fcntl
import json
from pathlib import Path
import subprocess
import sys
import time

root = Path(__file__).resolve().parents[1]
local = root / ".local"
lock = (local / "regression.lock").open("a")
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit("A Raidboard regression is already active. No second run started.")

if sys.argv[1:] not in ([], ["mini"], ["11"]):
    sys.exit("Usage: Scripts/regression.sh [mini|11]")
mini = sys.argv[1:] != ["11"]
name = "Raidboard Mini" if mini else "Raidboard 11"
inventory = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
matches = [d for devices in inventory["devices"].values() for d in devices if d["name"] == name]
if len(matches) != 1:
    sys.exit("Expected exactly one dedicated simulator named " + name)
target = matches[0]
if target["state"] not in ("Booted", "Shutdown"):
    sys.exit("Simulator is busy changing state.")
if any(d["state"] == "Booted" and d != target for group in inventory["devices"].values() for d in group):
    sys.exit("Another simulator is in use. No new simulator started.")
if subprocess.run(["pgrep", "-x", "Simulator"], stdout=subprocess.DEVNULL).returncode == 0:
    sys.exit("Close the test window before a headless run.")
udid = target["udid"]
out = local / time.strftime("run-%Y%m%d-%H%M%S")
out.mkdir()
print(name, out, flush=True)
booted_here = False
try:
    if target["state"] == "Shutdown":
        subprocess.run(["xcrun", "simctl", "boot", udid], check=True)
        booted_here = True
    subprocess.run(["xcrun", "simctl", "bootstatus", udid], check=True)
    result = out / "Tests.xcresult"
    command = ["nice", "-n", "15", "xcodebuild", "-project", "Raidboard.xcodeproj",
               "-scheme", "Raidboard", "-destination", "platform=iOS Simulator,id=" + udid,
               "-derivedDataPath", ".local/DerivedData", "-jobs", "1",
               "-parallel-testing-enabled", "NO", "-maximum-concurrent-test-simulator-destinations", "1",
               "-resultBundlePath", str(result), "test"]
    with (out / "test.log").open("w") as log:
        process = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT)
    if result.exists():
        summary = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                           "--path", str(result)])
        (out / "summary.json").write_bytes(summary)
        report = json.loads(summary)
        print({k: report.get(k) for k in ("result", "passedTests", "failedTests", "skippedTests")})
        if not report.get("passedTests") or report.get("skippedTests") or report.get("failedTests"):
            sys.exit("Incomplete run. Check " + str(out / "test.log"))
    else:
        sys.exit("Missing result bundle. Check " + str(out / "test.log"))
    if process.returncode == 0:
        with (out / "passed-tests.txt").open("w") as inventory:
            subprocess.run([sys.executable, "-B", "Scripts/inventory.py", str(result)],
                           stdout=inventory, check=True)
    sys.exit(process.returncode)
finally:
    if booted_here:
        subprocess.run(["xcrun", "simctl", "shutdown", udid], check=True)

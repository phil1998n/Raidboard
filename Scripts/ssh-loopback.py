#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright 2027 Philipp Niebler. Additional terms in ADDITIONAL-TERMS.md.
"""One local SSH handshake. The peer accepts no login and exposes no shell."""
from pathlib import Path
import base64
import hashlib
import json
import socket
import subprocess
import tempfile
import threading

root = Path(__file__).resolve().parents[1]
local = root / ".local"
local.mkdir(exist_ok=True)
if any(subprocess.run(["pgrep", "-x", name], stdout=subprocess.DEVNULL).returncode == 0
       for name in ("xcodebuild", "Simulator")):
    raise SystemExit("Another build or simulator window is active")
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "-j"]))["devices"]
active = [d for group in devices.values() for d in group if d["state"] == "Booted"]
if len(active) != 1 or active[0]["name"] != "Raidboard Mini":
    raise SystemExit("Start only the dedicated headless Raidboard Mini simulator")

with tempfile.TemporaryDirectory(dir=local) as folder, socket.socket() as listener:
    tmp = Path(folder)
    key = tmp / "fixture"
    subprocess.run(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
    public = base64.b64decode(key.with_suffix(".pub").read_text().split()[1])
    expected = base64.b64encode(hashlib.sha256(public).digest()).decode().rstrip("=")
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    listener.settimeout(180)
    port = listener.getsockname()[1]
    result = []

    def serve():
        with listener.accept()[0] as peer:
            peer.setblocking(True)
            # inetd mode serves only the accepted socket. There is no system
            # configuration, authorized key, authentication or forwarding.
            args = ["/usr/sbin/sshd", "-i", "-e", "-f", "/dev/null", "-h", str(key)]
            for option in ("UsePAM=no", "PermitRootLogin=no", "DenyUsers=*", "PasswordAuthentication=no",
                           "KbdInteractiveAuthentication=no", "PubkeyAuthentication=no",
                           "DisableForwarding=yes", "UseDNS=no", "LoginGraceTime=10"):
                args.extend(["-o", option])
            process = subprocess.run(args, stdin=peer, stdout=peer, stderr=subprocess.PIPE, timeout=20)
            error = process.stderr.decode(errors="replace")
            print(error[:400])
            result.append("Accepted " not in error)

    thread = threading.Thread(target=serve, daemon=True)
    thread.start()
    with tempfile.NamedTemporaryFile(mode="w", prefix="LocalSSH", suffix=".swift", dir=root / "RaidboardTests") as test:
        test.write("""
import XCTest
@testable import Raidboard
@MainActor final class SSHLoopbackTests: XCTestCase {
    func testHostKeyWithoutLogin() async throws {
        let key = try await SSHSession.fixtureHandshake(port: PORT)
        XCTAssertEqual(key.fingerprint, "SHA256:DIGEST")
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
    }
}
""".replace("PORT", str(port)).replace("DIGEST", expected))
        test.flush()
        subprocess.run(["nice", "-n", "15", "xcodebuild", "-project", "Raidboard.xcodeproj", "-scheme", "Raidboard",
                        "-destination", "platform=iOS Simulator,id=" + active[0]["udid"],
                        "-derivedDataPath", ".local/DerivedData", "-jobs", "1", "-parallel-testing-enabled", "NO",
                        "-only-testing:RaidboardTests/SSHLoopbackTests", "test"], cwd=root, check=True, timeout=240)
    thread.join(timeout=20)
    if result != [True]:
        raise SystemExit("No completed pre-authentication session")

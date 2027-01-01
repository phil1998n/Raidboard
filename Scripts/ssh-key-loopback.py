#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2027 Philipp Niebler
# SPDX-License-Identifier: GPL-3.0-only
# Additional terms in ADDITIONAL-TERMS.md.
"""Key sign-in, container log and usage against a temporary OpenSSH service on 127.0.0.1.

Usage: ssh-key-loopback.py <simulator UDID> <derived data>. Needs a finished build-for-testing.
The service only accepts the throwaway key of the test and ends with this script. It runs nothing but
the commands below, and "docker" is a small stand-in."""
import getpass, os, socket, subprocess, sys, tempfile, threading, time
from pathlib import Path

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as folder, socket.socket() as listener:
    tmp = Path(folder).resolve()
    host, keys = tmp / "host", tmp / "authorized_keys"
    subprocess.run(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(host)], check=True)
    keys.touch(0o600)
    docker, run = tmp / "docker", tmp / "run"
    ended = tmp / "ended"
    docker.write_text("""#!/bin/bash
case "$*" in
"logs --timestamps --tail 5000 --follow %s") echo tail; for n in {1..60}; do sleep 0.2; echo "tick $n" || exit; done ;;
"logs --timestamps %s") seq 1 200000; echo "on stderr" >&2 ;;
"logs --timestamps %s") exec yes ;;
"stats --no-stream"*) echo "0a0a0a0a0a0a;7.50%%;1.5GiB / 62.7GiB;2.39%%" ;;
*) echo unexpected; exit 1 ;;
esac
""" % ("0a" * 32, "0a" * 32, "0c" * 32))
    run.write_text("""#!/bin/bash
export PATH='%s':/usr/bin:/bin
case "$SSH_ORIGINAL_COMMAND" in
"echo raidboard-ok"|"docker logs "*) exec bash -c "$SSH_ORIGINAL_COMMAND" ;;
"while docker stats "*) bash -c "$SSH_ORIGINAL_COMMAND"; echo over > '%s' ;;
*) exit 1 ;;
esac
""" % (tmp, ended))
    docker.chmod(0o700)
    run.chmod(0o700)
    listener.bind(("127.0.0.1", 0))
    listener.listen(4)
    options = ["UsePAM=no", "PasswordAuthentication=no", "KbdInteractiveAuthentication=no", "StrictModes=no",
               "DisableForwarding=yes", "PermitTTY=no", "UseDNS=no", "LoginGraceTime=20",
               f"AuthorizedKeysFile={keys}", f"AllowUsers={getpass.getuser()}", f"ForceCommand={run}"]
    args = ["/usr/sbin/sshd", "-i", "-e", "-f", "/dev/null", "-h", str(host)] + [x for o in options for x in ("-o", o)]
    log = []

    def serve():
        while True:
            try:
                peer, _ = listener.accept()
            except OSError:
                return
            with peer:
                done = subprocess.run(args, stdin=peer, stdout=peer, stderr=subprocess.PIPE, timeout=30)
                log.append(done.stderr.decode(errors="replace"))

    threading.Thread(target=serve, daemon=True).start()
    env = os.environ | {"TEST_RUNNER_RB_SSH_PORT": str(listener.getsockname()[1]),
                        "TEST_RUNNER_RB_SSH_USER": getpass.getuser(), "TEST_RUNNER_RB_SSH_KEYS": str(keys)}
    result = subprocess.run(["xcodebuild", "test-without-building", "-project", "Raidboard.xcodeproj", "-scheme", "Raidboard",
                             "-destination", "id=" + sys.argv[1], "-derivedDataPath", sys.argv[2], "-parallel-testing-enabled", "NO",
                             "-only-testing:RaidboardTests/SSHIdentityTests/testRealServiceAcceptsOnlyTheInstalledKey",
                             "-only-testing:RaidboardTests/ContainerLogTests/testRealServiceDeliversLogFileAndUsageOverOneConnection"],
                            cwd=root, env=env, capture_output=True, text=True, timeout=180)
    print("\n".join(l for l in result.stdout.splitlines() if "error:" in l or "' passed" in l or "' failed" in l or "skipped" in l))
    accepted = sum("Accepted publickey" in l for l in log)
    for _ in range(80):
        if ended.exists():
            break
        time.sleep(0.1)
    print("accepted:", accepted, "of", len(log), "- usage loop ended with the connection:", ended.exists())
    if result.returncode or accepted != 14 or not ended.exists():
        print("\n".join(log)[-1500:])
        raise SystemExit("The key sign-in did not work")

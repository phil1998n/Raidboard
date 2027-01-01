# SPDX-FileCopyrightText: 2026 Philipp Niebler
# SPDX-License-Identifier: GPL-3.0-only
"""Generate public test samples offline. Print Swift source, never the temporary keys."""
import base64
from pathlib import Path
import subprocess
import tempfile
import textwrap

local = Path(__file__).resolve().parents[1] / ".local"
local.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir=local) as folder:
    tmp = Path(folder)

    def openssl(*args):
        return subprocess.run(["/usr/bin/openssl", *args], cwd=tmp, check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout

    (tmp / "root.cnf").write_text("""[req]
distinguished_name=dn
x509_extensions=ca
prompt=no
[dn]
CN=Raidboard Synthetic Authority
[ca]
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
""")
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-x509", "-sha256", "-days", "5000",
            "-config", "root.cnf", "-keyout", "root.key", "-out", "root.pem")
    # Set each subject in its own config. LibreSSL with prompt=no can
    # otherwise retain the config subject even when -subj is supplied.
    (tmp / "server.cnf").write_text("""[req]
distinguished_name=dn
prompt=no
[dn]
CN=storage.invalid
""")
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-sha256", "-new",
            "-config", "server.cnf", "-keyout", "server.key", "-out", "server.csr")
    openssl("req", "-new", "-sha256", "-config", "root.cnf", "-key", "server.key", "-out", "twin.csr")
    samples = [("short", 180, "serverAuth"), ("medium", 730, "serverAuth"),
               ("long", 3650, "serverAuth"), ("client", 180, "clientAuth"), ("twin", 180, "serverAuth")]
    for serial, (name, days, purpose) in enumerate(samples, 10):
        (tmp / "leaf.cnf").write_text("""[tls]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
subjectAltName=DNS:storage.invalid
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid
extendedKeyUsage=""" + purpose + "\n")
        csr = "twin.csr" if name == "twin" else "server.csr"
        openssl("x509", "-req", "-in", csr, "-CA", "root.pem", "-CAkey", "root.key",
                "-set_serial", str(serial), "-sha256", "-days", str(days), "-extfile", "leaf.cnf",
                "-extensions", "tls", "-out", name + ".pem")
        openssl("verify", "-CAfile", "root.pem", name + ".pem")
        subject = openssl("x509", "-in", name + ".pem", "-noout", "-subject")
        assert (b"storage.invalid" in subject) == (name != "twin")
    openssl("ecparam", "-genkey", "-name", "prime256v1", "-noout", "-out", "ec.key")
    openssl("req", "-new", "-sha256", "-config", "server.cnf", "-key", "ec.key", "-out", "ec.csr")
    (tmp / "ec.cnf").write_text((tmp / "leaf.cnf").read_text().replace("authorityKeyIdentifier=keyid", ""))
    openssl("x509", "-req", "-in", "ec.csr", "-signkey", "ec.key", "-days", "180", "-sha256",
            "-set_serial", "15", "-extfile", "ec.cnf", "-extensions", "tls", "-out", "ec.pem")

    print("""// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

// Generated with Scripts/private_ca.py. Synthetic public certificates only.
enum AuthoritySamples {""")
    for name in ["root", "ec"] + [entry[0] for entry in samples]:
        der = openssl("x509", "-in", name + ".pem", "-outform", "DER")
        lines = textwrap.wrap(base64.b64encode(der).decode(), 96)
        print('    static let ' + name + ' = """')
        for line in lines:
            print("        " + line)
        print('        """')
    print("}")

"""Offline HTTPS and direct HTTP integration. Only 127.0.0.1, ephemeral keypair, no imported trust or real credentials."""
from contextlib import ExitStack
import base64
import fcntl
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import urlsplit, parse_qs

if sys.argv[1:] not in ([], ["--login"], ["--docker"], ["--admin"]):
    raise SystemExit("Usage: python3 -B Scripts/loopback.py [--login|--docker|--admin]")
admin_only = sys.argv[1:] == ["--admin"]
docker_only = sys.argv[1:] == ["--docker"]
login_only = sys.argv[1:] == ["--login"]
suite = "-only-testing:RaidboardUITests/LoopbackFlow"
selection = [suite + "/" + test for test in (
    "testChangeAfterLocalApprovalStopsBeforeCredentialOrSecondProbe",
    "testLoginRedirectCannotLoop", "testLoginRejectsOtherPortBeforeApproval",
    "testLoginRedirectResumesOnlyAfterSuccessOnSameOrigin"
)] if login_only else [suite]

if admin_only:
    selection = [suite + "/testProtectedWebPagesUseThePinnedOriginAndDiscardCookies"]

if docker_only:
    selection = [suite + "/testLiveDockerStatsAndOneConfirmedRestart"]

root = Path(__file__).resolve().parents[1]
local = root / ".local"
local.mkdir(exist_ok=True)
lock = (local / "regression.lock").open("a")
fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
active = [d for group in devices["devices"].values() for d in group if d["state"] == "Booted"]
if len(active) != 1 or active[0]["name"] != "Raidboard Mini":
    raise SystemExit("Boot only Raidboard Mini first")
if subprocess.run(["pgrep", "-x", "xcodebuild"], stdout=subprocess.DEVNULL).returncode == 0:
    raise SystemExit("Another build is active")
events = []
rotation = []
other_events = []
plain_events = []
redirect_events = []
drop_events = []
issuer_attempts = []
issuer_requests = []
clients = set()


class Lab(BaseHTTPRequestHandler):
    timeline = events
    scopes = "role:viewer,array:update,docker:update,vms:update,notifications:update"
    key = "synthetic"
    prefix = ["probe", "viewer"]

    def log_message(self, *args):
        pass

    def reply(self, body, mime="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        page = urlsplit(self.path)
        q = parse_qs(page.query)
        if page.path != "/ApiKeyAuthorize" or q.get("scopes") != [self.scopes] or self.headers.get("x-api-key"):
            self.send_error(404)
            return
        assert urlsplit(q["redirect_uri"][0]).hostname == "localhost"
        self.timeline.append("viewer")
        self.reply("""<!doctype html><meta name="viewport" content="width=device-width">
        <button style="font-size:24px" onclick="grant()">Allow lab read</button>
        <script>function grant(){
          let q = new URL(location.href).searchParams;
          location.href = q.get('redirect_uri') + '?api_key=synthetic&state=' + q.get('state')
        }</script>""", "text/html")

    def do_POST(self):
        assert self.path == "/graphql" and "Cookie" not in self.headers
        length = int(self.headers["Content-Length"])
        assert 0 < length < 65536
        query = json.loads(self.rfile.read(length))
        if query == {"query": "{__typename info @skip(if:true){versions{core{unraid}}}}"}:
            assert (self.timeline is direct_events or self.timeline is auto_events) and "x-api-key" not in self.headers
            self.timeline.append("discovery")
            self.reply({"data": {"__typename": "Query"}})
            return
        if query == {"query": "{__typename}"}:
            assert "x-api-key" not in self.headers
            self.timeline.append("probe")
            self.reply({"data": {"__typename": "Query"}})
            return
        if self.headers.get("x-api-key") != self.key or self.timeline[:len(self.prefix)] != self.prefix:
            self.timeline.append("unexpected credential")
            self.send_error(403)
            return
        info = {"id": "info:demo", "os": {"hostname": "Loopback Lab"},
                "versions": {"core": {"unraid": "7.2.0", "api": "4.37.5"}}}
        rows = {"Identity": {"info": info}, "System": {"info": info, "metrics": {}},
                "Me": {"me": {"roles": ["VIEWER"], "permissions": [
                    {"resource": r, "actions": ["READ_ANY"]} for r in ["INFO", "ARRAY"]]}},
                "Array": {"array": {"state": "STARTED", "capacity": {"kilobytes": {
                    "total": "2", "free": "1", "used": "1"}}, "disks": [], "parities": [], "caches": [],
                    "parityCheckStatus": {"status": "NEVER_RUN"}}}}
        if isinstance(self, Containers):
            self.docker_rows(rows, query)
        name = query["operationName"]
        if isinstance(self, LoginRedirect) and name == "System":
            cpu = 53 if self.timeline.count("System") >= 2 else 17
            rows[name]["metrics"] = {"cpu": {"percentTotal": cpu}}
        if isinstance(self, LoginRedirect) and name == "Identity" and self.timeline.count("System") == 3:
            time.sleep(3)  # make the saved reading observable during startup
        if name == "Array" and isinstance(self, LoginRedirect):
            array = rows["Array"]["array"]
            array["capacity"]["kilobytes"] = {"total": "12000000000", "used": "3000000002", "free": "9000000000"}
            array["disks"] = [{"id": f"lab-{i}", "fsSize": "6000000000",
                               "fsUsed": "1500000001", "fsFree": "4500000000"} for i in range(2)]
            array["parities"] = [{"id": "p1"}]
            array["parityCheckStatus"] = {"status": "RUNNING", "progress": 37, "errors": 0}
        elif name == "Array" and "Array" in self.timeline:
            rows["Array"]["array"]["capacity"]["kilobytes"] = {
                "total": "3906250000", "free": "976562500", "used": "2929687500"}
        self.timeline.append(name)
        self.reply({"data": rows[name]})


class Plain(Lab):
    protocol_version = "HTTP/1.1"
    timeline = plain_events
    prefix = ["probe"]

    def do_POST(self):
        clients.add(self.client_address)
        assert self.headers["Host"] == "127.0.0.1:" + str(self.server.server_port)
        assert not any(h in self.headers for h in ["Authorization", "Proxy-Authorization", "Cookie"])
        super().do_POST()


class Drop(Lab):
    protocol_version = "HTTP/1.1"
    timeline = drop_events
    prefix = ["probe"]

    def do_POST(self):
        super().do_POST()
        self.close_connection = True


class Redirect(Plain):
    def do_POST(self):
        assert self.path == "/graphql" and "x-api-key" not in self.headers
        assert json.loads(self.rfile.read(int(self.headers["Content-Length"]))) == {"query": "{__typename}"}
        redirect_events.append("probe")
        self.send_response(307)
        self.send_header("Location", "http://127.0.0.1:" + str(plain.server_port) + "/graphql")
        self.send_header("Content-Length", "0")
        self.end_headers()


class SecondAddress(Lab):
    timeline = other_events
    prefix = ["probe"]

    @property
    def key(self):
        return "renewed-test" if self.timeline.count("Array") >= 2 else "remote-test"


class RotatingServer(ThreadingHTTPServer):
    def certificate_context(self):
        return alternate if rotation else context

    def get_request(self):
        client, address = super().get_request()
        layer = self.certificate_context()
        try:
            client.settimeout(8)
            return layer.wrap_socket(client, server_side=True), address
        except OSError:
            client.close()
            raise


class UnknownIssuerServer(RotatingServer):
    def certificate_context(self):
        issuer_attempts.append("TLS")
        return unknown


class UnexpectedRequest(Lab):
    def handle(self):
        issuer_requests.append("connection accepted")


class RenewalServer(RotatingServer):
    def certificate_context(self):
        return renewal if other_events.count("Array") >= 2 else alternate


class Rotation(Lab):
    def do_POST(self):
        if "x-api-key" in self.headers or rotation:
            rotation.append("unexpected request")
            self.send_error(403)
            return
        assert self.path == "/graphql"
        assert json.loads(self.rfile.read(int(self.headers["Content-Length"]))) == {"query": "{__typename}"}
        rotation.append("anonymous probe")
        self.reply({"data": {"__typename": "Query"}})


def untrusted_chain(tmp):
    # A CA-signed leaf with a matching IP SAN. Never register the issuer.
    (tmp / "ca.cnf").write_text("""[req]
distinguished_name=dn
x509_extensions=ca
prompt=no
[dn]
CN=Raidboard Loopback Test CA
[ca]
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
""")

    def issue(*args):
        subprocess.run(["openssl", *args], check=True, cwd=tmp, stderr=subprocess.DEVNULL)

    issue("req", "-newkey", "rsa:2048", "-nodes", "-x509", "-sha256", "-days", "30",
          "-config", "ca.cnf", "-keyout", "ca.key", "-out", "ca.pem")
    issue("req", "-newkey", "rsa:2048", "-nodes", "-new", "-sha256", "-config", "lab.cnf",
          "-keyout", "unknown.key", "-out", "lab.csr")
    issue("x509", "-req", "-in", "lab.csr", "-CA", "ca.pem", "-CAkey", "ca.key",
          "-set_serial", "41", "-sha256", "-days", "1", "-extfile", "lab.cnf",
          "-extensions", "ext", "-out", "unknown.pem")
    issue("verify", "-CAfile", "ca.pem", "unknown.pem")
    layer = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    layer.load_cert_chain(tmp / "unknown.pem", tmp / "unknown.key")
    (tmp / "ca.key").unlink()
    (tmp / "unknown.key").unlink()
    return layer


def new_context(tmp, days=1):
    subprocess.run(["openssl", "req", "-newkey", "rsa:2048", "-nodes", "-x509", "-sha256",
                    "-days", str(days), "-config", "lab.cnf", "-keyout", "key.pem", "-out", "cert.pem"],
                   check=True, cwd=tmp, stderr=subprocess.DEVNULL)
    layer = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    layer.load_cert_chain(tmp / "cert.pem", tmp / "key.pem")
    (tmp / "key.pem").unlink()
    return layer


repeat_events, direct_events, swapped_events, client_events, redirect_tls = [], [], [], [], []


class Session(Lab):
    protocol_version = "HTTP/1.1"
    prefix = ["probe"]
    timeline = repeat_events

    def do_POST(self):
        assert self.headers["Host"] == "127.0.0.1:" + str(self.server.server_port)
        assert not any(h in self.headers for h in ["Authorization", "Proxy-Authorization", "Cookie"])
        super().do_POST()


class Admin(Session):
    timeline = []
    prefix = ["probe", "probe"]
    visits = []
    outside = ""

    def do_GET(self):
        if self.path not in ("/Dashboard", "/Settings"):
            self.send_error(404)
            return
        assert not any(name in self.headers for name in ["Authorization", "Proxy-Authorization", "x-api-key"])
        self.visits.append(self.path)
        start = self.path == "/Dashboard"
        assert self.headers.get("Cookie") == (None if start else "admin=fixture")
        url, label = ("/Settings", "Local settings") if start else (self.outside, "Change port")
        html = (f'<meta name="viewport" content="width=device-width"><a style="font-size:24px" href="{url}">{label}</a>'
                f'<img src="{self.outside}">').encode()
        self.send_response(200)
        if start:
            self.send_header("Set-Cookie", "admin=fixture; Path=/; Secure; HttpOnly")
        self.send_header("Content-Length", str(len(html)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(html)


class Containers(Session):
    timeline = []
    stats = []
    prefix = ["probe", "probe"]
    restarted = False

    def docker_rows(self, rows, query):
        rows["Me"]["me"]["permissions"].append({"resource": "DOCKER", "actions": ["READ_ANY", "UPDATE_ANY"]})
        rows["Containers"] = {"docker": {"containers": [
            {"id": "docker:001122334455667788", "names": ["/notes"], "image": "fixture",
             "state": "RUNNING", "status": "Up 3 seconds" if Containers.restarted else "Up 2 hours",
             "isUpdateAvailable": False, "ports": [], "autoStart": True}]}}
        if query["operationName"] == "ContainerRestart":
            assert not Containers.restarted
            assert query["variables"] == {"id": "docker:001122334455667788"}
            assert query["query"] == "mutation ContainerRestart ($id: PrefixedID!) { docker { restart(id: $id) { id } } }"
            assert self.timeline[-3:] == ["Identity", "Me", "Containers"]
            Containers.restarted = True
            rows["ContainerRestart"] = {"docker": {"restart": query["variables"]}}

    def do_GET(self):
        if self.path != "/graphql":
            self.send_error(404)
            return
        assert self.headers["Upgrade"].lower() == "websocket"
        assert "graphql-transport-ws" in self.headers["Sec-WebSocket-Protocol"]
        assert not self.headers.get("x-api-key")
        nonce = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(nonce.encode()).digest()).decode())
        self.send_header("Sec-WebSocket-Protocol", "graphql-transport-ws")
        self.end_headers()
        self.close_connection = True
        self.connection.settimeout(20)

        def receive():
            opcode, size = self.rfile.read(2)
            assert opcode == 129 and size & 128
            size &= 127
            if size == 126:
                size = int.from_bytes(self.rfile.read(2), "big")
            assert size <= 2048
            mask = self.rfile.read(4)
            return json.loads(bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size))))

        def send(obj):
            body = json.dumps(obj).encode()
            self.wfile.write(bytes([129, 126]) + len(body).to_bytes(2, "big") + body if len(body) >= 126
                             else bytes([129, len(body)]) + body)

        assert receive() == {"type": "connection_init", "payload": {"x-api-key": "synthetic"}}
        send({"type": "connection_ack"})
        sub = receive()
        assert sub["type"] == "subscribe" and sub["payload"]["operationName"] == "ContainerStats"
        assert "dockerContainerStats { id cpuPercent memUsage memPercent }" in sub["payload"]["query"]
        self.stats.append("subscribe")
        sample = {"id": "\x1b[2J\x1b[H001122334455", "cpuPercent": 7.25, "memPercent": 1.75, "memUsage": "100MiB / 6GiB"}
        # A container without values must not end the readings of the others.
        send({"id": sub["id"], "type": "next", "payload": {"data": None, "errors": [{"message": "Cannot return null"}]}})
        try:
            for _ in range(20):
                send({"id": sub["id"], "type": "next", "payload": {"data": {"dockerContainerStats": sample}}})
                time.sleep(1)
        except (BrokenPipeError, OSError):
            pass


class Direct(Session):
    timeline = direct_events
    prefix = ["discovery", "probe", "probe", "probe"]


home_events, auto_events = [], []


class LoginRedirect(Session):
    timeline = []
    prefix = ["probe", "probe", "authorize", "login", "wrong", "login", "submit", "viewer", "probe"]
    original = None
    landing = "/Dashboard"

    def redirect_to(self, location, status=302):
        self.send_response(status)
        self.send_header("Location", location)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        assert self.headers.get("x-api-key") is None
        page = urlsplit(self.path)
        if page.path == "/ApiKeyAuthorize":
            if self.original is None:
                type(self).original = self.path
                self.timeline.append("authorize")
                self.redirect_to("/login")
            else:
                assert self.path == self.original
                assert self.headers.get("Cookie") == "session=fixture"
                assert self.timeline.count("submit") == 1 and self.timeline.count("viewer") == 0
                if isinstance(self, CycleLogin):
                    self.timeline.append("repeat")
                    assert self.timeline.count("repeat") == 1
                    self.redirect_to("/Dashboard")
                else:
                    super().do_GET()
        elif page.path == "/login":
            self.timeline.append("login")
            assert self.timeline.count("login") <= 2
            label = "Try login again" if "wrong" in self.timeline else "Try wrong password"
            self.reply('<meta name="viewport" content="width=device-width">'
                       '<form action="/login" method="post"><button style="font-size:24px">'
                       + label + '</button></form>', "text/html")
        elif page.path == "/Dashboard":
            self.reply("<html>Dashboard without approval</html>", "text/html")
        else:
            self.send_error(404)

    def do_POST(self):
        if self.path != "/login":
            return super().do_POST()
        assert "x-api-key" not in self.headers
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if "wrong" not in self.timeline:
            self.timeline.append("wrong")
            self.redirect_to("/login", 303)
            return
        self.timeline.append("submit")
        self.send_response(303)
        self.send_header("Set-Cookie", "session=fixture; Path=/; Secure; HttpOnly; SameSite=Lax")
        self.send_header("Location", self.landing)
        self.send_header("Content-Length", "0")
        self.end_headers()


class CycleLogin(LoginRedirect):
    timeline = []
    original = None


class ForeignLogin(LoginRedirect):
    timeline = []
    original = None


class ForeignTarget(Lab):
    timeline = []

    def do_GET(self):
        self.timeline.append("outside")
        self.send_error(403)


class LegacyLogin(Session):
    scopes = "role:viewer"
    timeline = []
    prefix = ["probe", "probe", "viewer", "probe"]

    def do_POST(self):
        if "x-api-key" not in self.headers:
            assert self.path == "/graphql"
            payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert payload == {"query": "{__typename}"}
            self.timeline.append("probe")
            self.reply({"errors": [{"message": "Unauthorized", "extensions": {"code": "UNAUTHORIZED"}}]})
            return
        super().do_POST()


class HomeLogin(Session):
    timeline = home_events
    prefix = ["probe", "probe", "viewer", "probe"]


class AutoPlain(Session):
    timeline = auto_events
    prefix = ["discovery", "probe"]


class Swapped(Session):
    timeline = swapped_events


class ClientOnly(Session):
    timeline = client_events


class TLSRedirect(Session):
    def do_POST(self):
        assert not any(h in self.headers for h in ["x-api-key", "Authorization", "Cookie"])
        assert json.loads(self.rfile.read(int(self.headers["Content-Length"]))) == {"query": "{__typename}"}
        redirect_tls.append("probe")
        self.send_response(307)
        self.send_header("Location", "http://other.invalid/graphql")
        self.send_header("Content-Length", "0")
        self.end_headers()


class SwapServer(RotatingServer):
    def certificate_context(self):
        return alternate if swapped_events else direct


class DirectServer(RotatingServer):
    def certificate_context(self):
        return direct


class LegacyServer(RotatingServer):
    def certificate_context(self):
        return legacy


class ClientServer(RotatingServer):
    def certificate_context(self):
        return client_only


with tempfile.TemporaryDirectory(dir=local) as folder:
    tmp = Path(folder)
    (tmp / "lab.cnf").write_text("""[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=127.0.0.1
[ext]
subjectAltName=IP:127.0.0.1
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
""")
    unknown = untrusted_chain(tmp)
    renewal = new_context(tmp)
    new_digest = hashlib.sha256(ssl.PEM_cert_to_DER_cert((tmp / "cert.pem").read_text())).hexdigest()
    new_fingerprint = ":".join(new_digest[i:i+2] for i in range(0, 64, 2)).upper()
    alternate = new_context(tmp)
    other_digest = hashlib.sha256(ssl.PEM_cert_to_DER_cert((tmp / "cert.pem").read_text())).hexdigest()
    other_fingerprint = ":".join(other_digest[i:i+2] for i in range(0, 64, 2)).upper()
    context = new_context(tmp)
    digest = hashlib.sha256(ssl.PEM_cert_to_DER_cert((tmp / "cert.pem").read_text())).hexdigest()
    fingerprint = ":".join(digest[i:i+2] for i in range(0, 64, 2)).upper()
    # Typical NAS lifetime, DNS-only SAN, connected by IP. Separate client-only negative control.
    config = tmp / "lab.cnf"
    dns = config.read_text().replace("IP:127.0.0.1", "DNS:tower.invalid").replace("CN=127.0.0.1", "CN=tower.invalid")
    config.write_text(dns)
    direct = new_context(tmp, 3650)
    direct_hash = hashlib.sha256(ssl.PEM_cert_to_DER_cert((tmp / "cert.pem").read_text())).hexdigest()
    # DNS-only SAN, no EKU extension, long-lived synthetic self-signed leaf.
    # A missing extension is distinct from an explicitly client-only purpose.
    config.write_text(dns.replace("tower.invalid", "nas.local").replace("extendedKeyUsage=serverAuth\n", ""))
    legacy = new_context(tmp, 36500)
    dumped = subprocess.check_output(["openssl", "x509", "-in", str(tmp / "cert.pem"), "-text", "-noout"])
    assert b"DNS:nas.local" in dumped and b"Extended Key Usage" not in dumped
    config.write_text(dns.replace("serverAuth", "clientAuth"))
    client_only = new_context(tmp, 3650)
    client_hash = hashlib.sha256(ssl.PEM_cert_to_DER_cert((tmp / "cert.pem").read_text())).hexdigest()
    for name in ["Raidboard", "RaidboardTests", "RaidboardUITests", "Raidboard.xcodeproj"]:
        shutil.copytree(root / name, tmp / name)
    for name in ["LICENSE", "ADDITIONAL-TERMS.md", "RaidboardInfo.plist"]:
        shutil.copy(root / name, tmp / name)
    with ExitStack() as servers:
        lab = servers.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Lab))
        second = servers.enter_context(RenewalServer(("127.0.0.1", 0), SecondAddress))
        change = servers.enter_context(RotatingServer(("127.0.0.1", 0), Rotation))
        plain = servers.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Plain))
        refusal = servers.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Redirect))
        dropped = servers.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Drop))
        repeat = servers.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Session))
        login_flow = servers.enter_context(LegacyServer(("127.0.0.1", 0), LoginRedirect))
        foreign_login = servers.enter_context(LegacyServer(("127.0.0.1", 0), ForeignLogin))
        foreign_target = servers.enter_context(LegacyServer(("127.0.0.1", 0), ForeignTarget))
        cycle_login = servers.enter_context(LegacyServer(("127.0.0.1", 0), CycleLogin))
        legacy_server = servers.enter_context(LegacyServer(("127.0.0.1", 0), LegacyLogin))
        admin = servers.enter_context(DirectServer(("127.0.0.1", 0), Admin))
        Admin.outside = f"https://127.0.0.1:{foreign_target.server_port}/wrong"
        docker = servers.enter_context(DirectServer(("127.0.0.1", 0), Containers))
        home = servers.enter_context(DirectServer(("127.0.0.1", 0), HomeLogin))
        auto = servers.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), AutoPlain))
        pinned = servers.enter_context(DirectServer(("127.0.0.1", 0), Direct))
        swap = servers.enter_context(SwapServer(("127.0.0.1", 0), Swapped))
        tls_redirect = servers.enter_context(DirectServer(("127.0.0.1", 0), TLSRedirect))
        client = servers.enter_context(ClientServer(("127.0.0.1", 0), ClientOnly))
        issuer = servers.enter_context(UnknownIssuerServer(("127.0.0.1", 0), UnexpectedRequest))
        lab.socket = context.wrap_socket(lab.socket, server_side=True)
        test = (root / "Scripts/LoopbackFlow.swift").read_text()
        test = test.replace("ISSUER_PORT", str(issuer.server_port))
        test = test.replace("DROPPED_PORT", str(dropped.server_port))
        test = test.replace("PLAIN_PORT", str(plain.server_port)).replace("REFUSE_PORT", str(refusal.server_port))
        ForeignLogin.landing = f"https://127.0.0.1:{foreign_target.server_port}/Dashboard"
        additional = {"ADMIN_PORT": admin, "CONTAINER_PORT": docker, "FOREIGN_LOGIN_PORT": foreign_login, "CYCLE_LOGIN_PORT": cycle_login,
                      "FOREIGN_TARGET_PORT": foreign_target, "LOGIN_FLOW_PORT": login_flow, "LEGACY_PORT": legacy_server, "HOME_LOGIN_PORT": home, "AUTO_HTTP_PORT": auto,
                      "REPEAT_PORT": repeat, "DIRECT_PORT": pinned, "SWAP_PORT": swap,
                      "CLIENT_PORT": client, "REDIRECT_TLS_PORT": tls_redirect}
        test = test.replace("DIRECT_DIGEST", direct_hash).replace("CLIENT_DIGEST", client_hash)
        for token, server in additional.items():
            test = test.replace(token, str(server.server_port))
        for server in (plain, refusal, dropped, issuer, *additional.values()):
            threading.Thread(target=server.serve_forever, daemon=True).start()
        assert len({fingerprint, other_fingerprint, new_fingerprint}) == 3
        test = test.replace("ROTATION_PORT", str(change.server_port)).replace("NEW_DIGEST", new_fingerprint)
        test = test.replace("SECOND_PORT", str(second.server_port)).replace("SECOND_DIGEST", other_fingerprint)
        threading.Thread(target=second.serve_forever, daemon=True).start()
        (tmp / "RaidboardUITests/LoopbackFlow.swift").write_text(
            test.replace("PORT_NUMBER", str(lab.server_port)).replace("CERT_DIGEST", fingerprint))
        threading.Thread(target=change.serve_forever, daemon=True).start()
        threading.Thread(target=lab.serve_forever, daemon=True).start()
        try:
            subprocess.run(["nice", "-n", "15", "xcodebuild", "-project", "Raidboard.xcodeproj",
                            "-scheme", "Raidboard", "-destination", "platform=iOS Simulator,id=" + active[0]["udid"],
                            "-jobs", "1", "-parallel-testing-enabled", "NO", "-derivedDataPath",
                            str(local / "LabDerivedData"),
                            "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) RAIDBOARD_LOOPBACK_LAB",
                            "test", *selection],
                           cwd=tmp, check=True, timeout=1200)
            if not login_only and not docker_only:
                assert Admin.visits == ["/Dashboard", "/Settings"] * 2 and not ForeignTarget.timeline
            if admin_only:
                sys.exit(0)
            if not login_only:
                trace = Containers.timeline
                assert Containers.stats and trace.count("ContainerRestart") == 1
                assert trace[trace.index("ContainerRestart")+1:].count("Containers") >= 2
            if docker_only:
                sys.exit(0)
            read = ["Identity", "Me", "System", "Array"]
            # First read after the web grant, immediate poll and system tick,
            # then a new process. No additional login or credential on a probe.
            initial = LoginRedirect.prefix + read
            poll = ["probe"] * 3 + read
            tick = ["probe"] * 3 + read[:3]
            required = initial + poll + tick + poll
            assert LoginRedirect.timeline[:len(required)] == required
            last = LoginRedirect.timeline[len(required):]
            assert last == poll[:len(last)]
            assert CycleLogin.timeline == LoginRedirect.prefix[:-2] + ["repeat"]
            assert ForeignLogin.timeline == LoginRedirect.prefix[:-2] and not ForeignTarget.timeline
            assert swapped_events == ["probe"]
            if login_only:
                sys.exit(0)
            assert issuer_attempts and not issuer_requests
            assert rotation == ["anonymous probe"]
            assert auto_events == ["discovery", "probe"] + read
            assert LegacyLogin.timeline == ["probe", "probe", "viewer", "probe"] + read
            assert home_events == ["probe", "probe", "viewer", "probe"] + read
            assert direct_events == ["discovery"] + (["probe"] * 3 + read) * 2
            assert repeat_events == ["probe"] + (["probe"] + read) * 2
            assert swapped_events == redirect_tls == ["probe"] and not client_events
            assert plain_events == ["probe"] + read and len(clients) == 1
            assert redirect_events == ["probe"] and drop_events == ["probe"]
            assert events == ["probe", "viewer"] + read + ["probe"] + read
            assert other_events == (["probe"] + read) * 4
        finally:
            print("Admin", Admin.visits, "outside", len(ForeignTarget.timeline), Admin.timeline)
            print("Docker", Containers.timeline, Containers.stats)
            print("Sign-in", LoginRedirect.timeline, "cycle", CycleLogin.timeline,
                  "foreign", ForeignLogin.timeline, "off-origin requests", len(ForeignTarget.timeline))
            print("Manual sessions", repeat_events, direct_events, "pin change", swapped_events,
                  "client-only", client_events, "TLS redirect", redirect_tls)
            for server in (plain, refusal, dropped, issuer, *additional.values()):
                server.shutdown()
            print("Issuer TLS attempts", len(issuer_attempts), "accepted connections", len(issuer_requests))
            print("Direct lab events", plain_events, "clients", len(clients), "redirect", redirect_events, "dropped", drop_events)
            second.shutdown()
            print("Second address events", other_events)
            change.shutdown()
            print("Rotation lab events", rotation)
            lab.shutdown()
            print("Local lab events", events)

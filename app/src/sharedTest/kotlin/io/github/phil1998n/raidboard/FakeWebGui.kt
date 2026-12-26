// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import java.net.URLDecoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.serialization.json.JsonPrimitive
import mockwebserver3.MockResponse
import mockwebserver3.RecordedRequest
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/**
 * Weboberfläche des nachgestellten Servers. Verhält sich wie .login.php, local_prepend.php, ShareData.php und
 * update.htm aus Unraid 7.4.1: Umleitung nach der Anmeldung, 302 ohne Sitzung, 403 ohne Schutzschlüssel.
 */
class FakeWebGui {
    val password = "rootpass"
    val token = "ABCDEF0123456789"
    /** Alle Änderungen mit Pfad und Feldern, ohne die Anmeldungen. */
    val changes = CopyOnWriteArrayList<Pair<String, Map<String, String>>>()
    val signIns = CopyOnWriteArrayList<String>()
    /** Seiten, die eine angemeldete Webansicht geladen hat. */
    val pagesInWebView = CopyOnWriteArrayList<String>()
    val shares = ConcurrentHashMap<String, Map<String, String>>()
    val exports = ConcurrentHashMap<String, Map<String, String>>()
    /** Zusätzlicher Inhalt einer Seite, wie ihn ein Plugin liefert. */
    val extras = ConcurrentHashMap<String, String>()
    val redirects = ConcurrentHashMap<String, String>()
    @Volatile var failedSignIns = 0
    @Volatile var session: String? = null
    @Volatile var measuring = false
    @Volatile var ignoresChanges = false
    /** Ersetzt die Antwort auf eine Änderung, etwa durch einen Verbindungsabbruch. */
    @Volatile var changeAnswer: (() -> MockResponse)? = null

    @Volatile var moverRunning = false
    /** Platten, die gerade schlafen. */
    @Volatile var asleep = setOf("disk2")

    /** Antwort des NUT-Plugins, `null` ohne Plugin. */
    @Volatile var nut: String? = null

    /** Antwort des Raidboard-Plugins auf eine Änderung, `null` ohne Plugin. */
    @Volatile var plugin: ((Map<String, String>) -> String)? = null

    init {
        shares["media"] = mapOf(
            "name" to "media", "nameOrig" to "media", "comment" to "Filme", "allocator" to "highwater", "splitLevel" to "2",
            "floor" to "1000000", "include" to "disk1,disk2", "exclude" to "", "useCache" to "yes", "cachePool" to "cache",
            "cachePool2" to "", "cow" to "auto",
        )
        exports["media"] = mapOf("export" to "e", "security" to "public", "caseSensitive" to "auto", "volsizelimit" to "", "readList" to "", "writeList" to "")
    }

    fun answer(request: RecordedRequest): MockResponse {
        val path = request.url.encodedPath
        val fields = request.body?.utf8().orEmpty().split('&').filter { '=' in it }.associate {
            URLDecoder.decode(it.substringBefore('='), "UTF-8") to URLDecoder.decode(it.substringAfter('='), "UTF-8")
        }
        if (path == "/login" && request.method == "POST") return signIn(fields)
        if (session == null || request.headers["Cookie"]?.contains("unraid_test=$session") != true) return redirect("/login")
        if (request.method == "POST") return change(path, fields)
        if ("Mozilla" in request.headers["User-Agent"].orEmpty()) pagesInWebView += path
        redirects[path]?.let { return redirect(it) }
        val name = request.url.queryParameter("name").orEmpty()
        return when (path) {
            "/Docker" -> html("").also { measuring = true }
            "/plugins/nut-dw/include/nut_status.php" ->
                MockResponse.Builder().code(if (nut == null) 404 else 200).addHeader("Content-Type", "text/plain").body(nut.orEmpty()).build()
            // Wie auf der echten Seite: gesperrt, solange er läuft.
            "/Settings/MoverSettings" -> html(
                "<form><input type=\"hidden\" name=\"csrf_token\" value=\"$token\"><input type=\"submit\" name=\"cmdStartMover\" value=\"Move\" ${if (moverRunning) "disabled" else ""}></form>" +
                    "<script>var csrf_token = \"$token\";</script>",
            )
            "/logout" -> redirect("/login").also { session = null }
            "/webGui/include/ShareData.php" -> FakeUnraid.json(json(shares[name]))
            "/webGui/include/ProtocolData.php" -> FakeUnraid.json(json(exports[name]))
            else -> html("${extras[path].orEmpty()}<h1>Unraid $path</h1><script>var csrf_token = \"$token\";</script>")
        }
    }

    /** Kanal der Docker-Seite. Zuerst kommt die gespeicherte alte Nachricht, frische erst, wenn die Seite geladen wurde. */
    fun channel(request: RecordedRequest): MockResponse {
        if (session == null || request.headers["Cookie"] != "unraid_test=$session" || request.url.encodedPath != "/sub/dockerload") return redirect("/login")
        return MockResponse.Builder().webSocketUpgrade(object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                webSocket.send("c1;99.00%;9GiB / 10GiB\n")
                if (measuring) webSocket.send("Error response from daemon\nc1;12.50%;1.5GiB / 6GiB\n")
            }
        }).build()
    }

    private fun signIn(fields: Map<String, String>): MockResponse {
        signIns += fields["password"].orEmpty()
        val blocked = failedSignIns >= 3
        if (!blocked && fields["username"] == "root" && fields["password"] == password) {
            failedSignIns = 0
            session = "s${signIns.size}"
            return redirect("/Main").newBuilder()
                .addHeader("Set-Cookie", "unraid_test=old; path=/; HttpOnly; SameSite=Strict")
                .addHeader("Set-Cookie", "unraid_test=$session; path=/; HttpOnly; SameSite=Strict").build()
        }
        failedSignIns++
        val error = if (failedSignIns >= 3) "<span id=\"countdown\"></span>" else "Invalid username or password"
        return html("<form action=\"/login\" method=\"POST\"><input name=\"username\"><input name=\"password\" type=\"password\"></form><p id=\"error\">$error</p>")
    }

    private fun change(path: String, fields: Map<String, String>): MockResponse {
        if (fields["csrf_token"] != token) return FakeUnraid.json("""{"error":"wrong csrf_token"}""", 403)
        changes += path to fields - "csrf_token"
        changeAnswer?.let { return it() }
        if (path == "/webGui/include/SmartInfo.php") return smart(fields)
        if (path == "/plugins/raidboard/include/action.php") {
            val answer = plugin?.invoke(fields) ?: return MockResponse.Builder().code(404).build()
            // Unraid nimmt sein eigenes Feld heraus, das Plugin prüft deshalb ein zweites.
            return FakeUnraid.json(if (fields["raidboard_token"] == token) answer else """{"ok":false,"error":"token"}""")
        }
        if (ignoresChanges) return html("")
        if (path == "/webGui/include/ToggleState.php") {
            val disk = fields["name"]
            val up = (fields["action"] ?: fields["device"]) == "up"
            val names = if (disk == null) setOf("disk1", "disk2") else setOf(disk)
            asleep = if (up) asleep - names else asleep + names
        }
        if ("cmdStartMover" in fields) moverRunning = true
        if (path != "/update.htm" || "shareName" !in fields) return html("")
        val name = fields.getValue("shareName")
        if ("cmdEditShare" in fields) shares[name] = shares[name].orEmpty() + mapOf(
            "name" to name, "nameOrig" to name, "comment" to fields["shareComment"].orEmpty(), "allocator" to fields["shareAllocator"].orEmpty(),
            "splitLevel" to fields["shareSplitLevel"].orEmpty(), "floor" to fields["shareFloor"].orEmpty(),
            "include" to fields["shareInclude"].orEmpty(), "exclude" to fields["shareExclude"].orEmpty(),
            "useCache" to fields["shareUseCache"].orEmpty(), "cachePool" to fields["shareCachePool"].orEmpty(),
            "cachePool2" to fields["shareCachePool2"].orEmpty(),
        )
        if ("changeShareSecurity" in fields) exports[name] = exports[name].orEmpty() + mapOf(
            "export" to fields["shareExport"].orEmpty(), "security" to fields["shareSecurity"].orEmpty(),
            "caseSensitive" to fields["shareCaseSensitive"].orEmpty(), "volsizelimit" to fields["shareVolsizelimit"].orEmpty(),
        )
        return html("")
    }

    /** Zeilen wie aus SmartInfo.php. Bei schlafenden Platten fehlen die Werte, das Modell nennt Unraid trotzdem. */
    private fun smart(fields: Map<String, String>): MockResponse {
        if (fields["name"] in asleep && fields["cmd"] == "attributes") return html("<tr><td colspan='10' style='text-align:center;padding-top:12px'>Attributes not available</td></tr>")
        return html(
            if (fields["cmd"] == "attributes") {
                "<tr class='warn'><td>5</td><td>Reallocated sector ct</td><td>0x0033</td><td>100</td><td>100</td><td>010</td><td>Pre-fail</td><td>Always</td><td>Never</td><td>8</td></tr>" +
                    "<tr><td>9</td><td>Power on hours</td><td>0x0032</td><td>097</td><td>097</td><td>000</td><td>Old age</td><td>Always</td><td>Never</td><td>26412 (3y, 5d, 12h)</td></tr>"
            } else {
                "<tr><td>Device model:</td><td>WDC WD40EFRX</td></tr><tr><td>Serial number:</td><td>WD-1 &amp; 2</td></tr>" +
                    "<tr><td>SMART overall-health:</td><td><span class='green-text'>Bestanden</span></td></tr>"
            },
        )
    }

    /** Fehlt der Eintrag, schickt Unraid einen leeren Text statt eines Objekts. */
    private fun json(values: Map<String, String>?) =
        values?.entries?.joinToString(",", "{", "}") { "${JsonPrimitive(it.key)}:${JsonPrimitive(it.value)}" } ?: "\"\""

    private fun html(body: String) = MockResponse.Builder().addHeader("Content-Type", "text/html").body("<!DOCTYPE html><html><body>$body</body></html>").build()
    private fun redirect(target: String) = MockResponse.Builder().code(302).addHeader("Location", target).build()
}

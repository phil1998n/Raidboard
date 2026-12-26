// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** Nachgestellter Unraid-Server. Antwortet wie die GraphQL-API und merkt sich jede Anfrage. */
class FakeUnraid(private val key: String = "secret-key") : AutoCloseable {
    val server = MockWebServer()
    val web = FakeWebGui()
    @Volatile var parityRunning = true
    val operations = CopyOnWriteArrayList<String>()
    val keysSeen = CopyOnWriteArrayList<String?>()
    val answers = mutableMapOf<String, () -> MockResponse>()
    private val sockets = CopyOnWriteArrayList<WebSocket>()
    /** Die Verbindung steht, aber es kommt kein Messwert. */
    @Volatile var silentStats = false
    var arrayState = "STARTED"
    /** Mit Passwort sind die Platten verschlüsselt, und nur dieses startet das Array. */
    var arrayPassword: String? = null
    /** Einträge der Abfrage `Alerts`, siehe [notification]. */
    @Volatile var alerts = emptyList<String>()
    /** Dateien unter /var/log, an die die API herankommt. */
    val logFiles = ConcurrentHashMap<String, String>()
    var roles = """["VIEWER"]"""
    var permissions = "[]"

    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.headers["Upgrade"] != null) return if (request.url.encodedPath == "/graphql") statsSocket() else web.channel(request)
                if (request.url.encodedPath != "/graphql") return web.answer(request)
                keysSeen += request.headers["x-api-key"]
                val body = Json.parseToJsonElement(request.body!!.utf8()).jsonObject
                val name = body["operationName"]?.jsonPrimitive?.content ?: "Probe"
                operations += name
                answers[name]?.let { return it() }
                if (request.headers["x-api-key"] != key) return error("Invalid CSRF token", "UNAUTHENTICATED")
                if (name == "SetArrayState") {
                    val wanted = body.getValue("variables").jsonObject.getValue("state").jsonPrimitive.content
                    arrayState = if (wanted == "STOP") "STOPPED" else "STARTED"
                }
                if (name == "StartEncryptedArray") {
                    // Ein falsches Passwort meldet auch das echte Unraid nicht.
                    if (body.getValue("variables").jsonObject.getValue("password").jsonPrimitive.content == arrayPassword) arrayState = "STARTED"
                }
                if (name == "LastLogLine") {
                    val file = logFiles[body.getValue("variables").jsonObject.getValue("file").jsonPrimitive.content]
                    return if (file == null) error("Failed to read log file", "INTERNAL_SERVER_ERROR") else data("""{"logFile":{"content":${JsonPrimitive(file)}}}""")
                }
                return defaults(name)?.let(::data) ?: error("no default for $name", "INTERNAL_SERVER_ERROR")
            }
        }
    }

    val url: String get() = server.url("/").toString().trimEnd('/')

    override fun close() {
        sockets.forEach { it.close(1001, null) }
        server.close()
    }

    /** `null` bei Abfragen, die kein Test braucht. Eine Ausnahme hier würde auf Android die App mitreißen. */
    private fun defaults(name: String): String? = when (name) {
        "Identity" -> """{"info":{"__typename":"Info","id":"i","os":{"id":"o","hostname":"Tower"},"versions":{"id":"v","core":{"unraid":"7.4.1","api":"4.37.16+abc"}}}}"""
        "Me" -> """{"me":{"id":"u","name":"key","roles":$roles,"permissions":$permissions}}"""
        "System" -> """{"info":{"id":"i","cpu":{"id":"c","brand":"i5"},"os":{"id":"o","hostname":"Tower","uptime":"2026-12-01T10:00:00.000Z"},"versions":{"id":"v","core":{"unraid":"7.4.1","api":"4.37.16"}}},"metrics":{"id":"m","cpu":{"id":"c","percentTotal":12.5},"memory":{"id":"r","total":"68719476736","available":34359738368,"percentTotal":50}}}"""
        "Temperatures" -> """{"metrics":{"id":"m","temperature":{"id":"t","sensors":[{"id":"s","name":"CPU","type":"CPU_PACKAGE","current":{"value":104,"unit":"FAHRENHEIT","status":"NORMAL"}}]}}}"""
        "Array" -> """{"array":{"id":"a","state":"$arrayState","capacity":{"kilobytes":{"free":"1000","used":"3000","total":"4000"}},
            "parities":[${disk("parity", 0, "PARITY")}],
            "disks":[${disk("disk1", 1, "DATA", spinning = "disk1" !in web.asleep, fsType = if (arrayPassword == null) "xfs" else "luks:xfs")},${disk("disk2", 2, "DATA", temp = "null", spinning = "disk2" !in web.asleep)},${disk("", 3, "DATA", status = "DISK_NP")}],
            "caches":[],"parityCheckStatus":{"date":null,"duration":null,"speed":"0","status":"${if (parityRunning) "RUNNING" else "COMPLETED"}","errors":null,"progress":41,"correcting":false,"paused":false,"running":$parityRunning}}}"""
        "Shares" -> """{"shares":[{"id":"s1","name":"media","free":1000,"used":3000,"size":0,"cache":true,"comment":"Filme"}]}"""
        "TemperatureLimits" -> """{"display":{"id":"d","hot":45,"max":55}}"""
        "Containers" -> """{"docker":{"id":"d","containers":[
            {"id":"c1","names":["/web"],"image":"nginx","state":"RUNNING","status":"Up","autoStart":true,"iconUrl":null,"webUiUrl":"javascript:alert(1)","isUpdateAvailable":true,"ports":[{"ip":"0.0.0.0","privatePort":80,"publicPort":8080,"type":"TCP"}]},
            {"id":"c2","names":["/Alpha"],"image":"db","state":"EXITED","status":"Exited","autoStart":false,"iconUrl":null,"webUiUrl":null,"isUpdateAvailable":null,"ports":[]}]}}"""
        "VirtualMachines" -> """{"vms":{"id":"v","domains":[{"id":"vm1","name":"HA","state":"RUNNING"}]}}"""
        "StartEncryptedArray" -> """{"array":{"setState":{"id":"a","state":"$arrayState"}}}"""
        "ParityHistory" -> """{"parityHistory":[
            {"date":"2026-12-01T03:00:00.000Z","duration":50400,"speed":"138.9 MB/s","status":"COMPLETED","errors":0},
            {"date":"2026-11-01T03:00:00.000Z","duration":3600,"speed":"150000000","status":"CANCELLED","errors":2},
            {"date":null,"duration":0,"speed":"0","status":"COMPLETED","errors":0}]}"""
        "Network" -> """{"info":{"id":"i","networkInterfaces":[{"id":"e","name":"eth0","macAddress":"1C:2D:3E:4F:5A:6B","speed":2500,"ipAddress":""},{"id":"b","name":"br0","macAddress":"1c:2d:3e:4f:5a:6b","speed":-1,"ipAddress":"192.168.1.10"}]},
            "metrics":{"id":"m","network":[${traffic("eth0")},${traffic("br0")},${traffic("vethab12")},${traffic("docker0")}]}}"""
        "Plugins" -> """{"installedUnraidPlugins":["dynamix.unraid.net.plg"${if (web.nut == null) "" else ",\"nut-dw.plg\""}${if (web.plugin == null) "" else ",\"raidboard.plg\""}]}"""
        "Ups" -> """{"upsDevices":[]}"""
        "Alerts" -> """{"notifications":{"id":"n","alerts":[],"warnings":[${alerts.joinToString()}]}}"""
        "ContainerStart" -> """{"docker":{"start":{"id":"c2"}}}"""
        "ContainerStop" -> """{"docker":{"stop":{"id":"c1"}}}"""
        "SetArrayState" -> """{"array":{"setState":{"id":"a","state":"$arrayState"}}}"""
        "CheckForUpdates" -> """{"refreshDockerDigests":true}"""
        "ContainerRestart" -> """{"docker":{"restart":{"id":"c1"}}}"""
        "VmStop" -> """{"vm":{"stop":false}}"""
        "NotificationSummary" -> """{"notifications":{"id":"n","overview":{"unread":{"__typename":"NotificationCounts","info":1,"warning":0,"alert":0,"total":1},"archive":{"__typename":"NotificationCounts","info":0,"warning":0,"alert":0,"total":0}}}}"""
        else -> null
    }

    /** Spricht graphql-transport-ws und schickt einen Messwert. */
    private fun statsSocket() = MockResponse.Builder().addHeader("Sec-WebSocket-Protocol", "graphql-transport-ws")
        .webSocketUpgrade(object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                sockets += webSocket
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                val message = Json.parseToJsonElement(text).jsonObject
                when (message.getValue("type").jsonPrimitive.content) {
                    "connection_init" -> {
                        val sent = message["payload"]?.jsonObject?.get("x-api-key")?.jsonPrimitive?.content
                        if (sent == key) webSocket.send("""{"type":"connection_ack"}""") else webSocket.close(4403, "Forbidden")
                    }
                    "subscribe" -> if (!silentStats) webSocket.send(
                        """{"id":${message["id"]},"type":"next","payload":{"data":{"dockerContainerStats":{"id":"server:\u001b[J\u001b[Hc1","cpuPercent":7.5,"memUsage":"1.5GiB / 62.7GiB","memPercent":2.4}}}}""",
                    )
                }
            }
        }).build()

    companion object {
        fun data(json: String) = json("""{"data":$json}""")
        fun error(message: String, code: String, data: String = "null") =
            json("""{"errors":[{"message":"$message","extensions":{"code":"$code"}}],"data":$data}""")

        fun json(body: String, status: Int = 200) =
            MockResponse.Builder().code(status).addHeader("Content-Type", "application/json").body(body).build()

        fun notification(id: String, at: String, subject: String = "Disk 3 is hot", importance: String = "WARNING") =
            """{"__typename":"Notification","id":"$id","title":"Temperature","subject":"$subject","description":"49 C","importance":"$importance","type":"UNREAD","timestamp":"$at"}"""

        private fun traffic(name: String) =
            """{"id":"$name","name":"$name","operstate":"up","bytesReceived":"5000","bytesSent":"1000","lastUpdated":"2026-12-23T10:00:00.000Z"}"""

        fun disk(name: String, idx: Int, type: String, status: String = "DISK_OK", temp: String = "35", spinning: Boolean = true, fsType: String = "xfs") =
            """{"__typename":"ArrayDisk","id":"$name$idx","idx":$idx,"name":"$name","device":"sd$idx","size":"4000","status":"$status","rotational":true,"temp":$temp,"numErrors":0,"fsSize":4000,"fsFree":1000,"fsUsed":3000,"type":"$type","fsType":"$fsType","comment":"","color":"GREEN_ON","isSpinning":$spinning}"""
    }
}

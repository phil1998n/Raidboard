package io.github.phil1998n.raidboard

import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest

/** Nachgestellter Unraid-Server. Antwortet wie die GraphQL-API und merkt sich jede Anfrage. */
class FakeUnraid(private val key: String = "secret-key") : AutoCloseable {
    val server = MockWebServer()
    val operations = CopyOnWriteArrayList<String>()
    val keysSeen = CopyOnWriteArrayList<String?>()
    val answers = mutableMapOf<String, () -> MockResponse>()
    var arrayState = "STARTED"
    var roles = """["VIEWER"]"""
    var permissions = "[]"

    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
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
                return data(defaults(name))
            }
        }
    }

    val url: String get() = server.url("/").toString().trimEnd('/')

    override fun close() = server.close()

    private fun defaults(name: String): String = when (name) {
        "Identity" -> """{"info":{"__typename":"Info","id":"i","os":{"id":"o","hostname":"Tower"},"versions":{"id":"v","core":{"unraid":"7.4.1","api":"4.37.16+abc"}}}}"""
        "Me" -> """{"me":{"id":"u","name":"key","roles":$roles,"permissions":$permissions}}"""
        "System" -> """{"info":{"id":"i","cpu":{"id":"c","brand":"i5"},"os":{"id":"o","hostname":"Tower","uptime":"2026-12-01T10:00:00.000Z"},"versions":{"id":"v","core":{"unraid":"7.4.1","api":"4.37.16"}}},"metrics":{"id":"m","cpu":{"id":"c","percentTotal":12.5},"memory":{"id":"r","total":"68719476736","available":34359738368,"percentTotal":50}}}"""
        "Temperatures" -> """{"metrics":{"id":"m","temperature":{"id":"t","sensors":[{"id":"s","name":"CPU","type":"CPU_PACKAGE","current":{"value":104,"unit":"FAHRENHEIT","status":"NORMAL"}}]}}}"""
        "Array" -> """{"array":{"id":"a","state":"$arrayState","capacity":{"kilobytes":{"free":"1000","used":"3000","total":"4000"}},
            "parities":[${disk("parity", 0, "PARITY")}],
            "disks":[${disk("disk1", 1, "DATA")},${disk("disk2", 2, "DATA", temp = "null", spinning = false)},${disk("", 3, "DATA", status = "DISK_NP")}],
            "caches":[],"parityCheckStatus":{"date":null,"duration":null,"speed":"0","status":"RUNNING","errors":null,"progress":41,"correcting":false,"paused":false,"running":true}}}"""
        "Containers" -> """{"docker":{"id":"d","containers":[
            {"id":"c1","names":["/web"],"image":"nginx","state":"RUNNING","status":"Up","autoStart":true,"iconUrl":null,"webUiUrl":"javascript:alert(1)","isUpdateAvailable":true,"ports":[{"ip":"0.0.0.0","privatePort":80,"publicPort":8080,"type":"TCP"}]},
            {"id":"c2","names":["/Alpha"],"image":"db","state":"EXITED","status":"Exited","autoStart":false,"iconUrl":null,"webUiUrl":null,"isUpdateAvailable":null,"ports":[]}]}}"""
        "VirtualMachines" -> """{"vms":{"id":"v","domains":[{"id":"vm1","name":"HA","state":"RUNNING"}]}}"""
        "SetArrayState" -> """{"array":{"setState":{"id":"a","state":"$arrayState"}}}"""
        "ContainerRestart" -> """{"docker":{"restart":{"id":"c1"}}}"""
        "VmStop" -> """{"vm":{"stop":false}}"""
        else -> error("no default for $name")
    }

    companion object {
        fun data(json: String) = json("""{"data":$json}""")
        fun error(message: String, code: String, data: String = "null") =
            json("""{"errors":[{"message":"$message","extensions":{"code":"$code"}}],"data":$data}""")

        fun json(body: String, status: Int = 200) =
            MockResponse.Builder().code(status).addHeader("Content-Type", "application/json").body(body).build()

        fun disk(name: String, idx: Int, type: String, status: String = "DISK_OK", temp: String = "35", spinning: Boolean = true) =
            """{"__typename":"ArrayDisk","id":"$name$idx","idx":$idx,"name":"$name","device":"sd$idx","size":"4000","status":"$status","rotational":true,"temp":$temp,"numErrors":0,"fsSize":4000,"fsFree":1000,"fsUsed":3000,"type":"$type","fsType":"xfs","comment":"","color":"GREEN_ON","isSpinning":$spinning}"""
    }
}

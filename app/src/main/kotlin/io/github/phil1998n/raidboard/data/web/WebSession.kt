// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import io.github.phil1998n.raidboard.data.api.parseMemoryUsage
import io.github.phil1998n.raidboard.data.net.ServerHttpClient
import io.github.phil1998n.raidboard.data.net.ServerUrl
import io.github.phil1998n.raidboard.data.net.failureForStatus
import io.github.phil1998n.raidboard.data.net.toFailure
import io.github.phil1998n.raidboard.data.plugin.parsePluginAnswer
import io.github.phil1998n.raidboard.data.plugin.toForm
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.BrowserSession
import io.github.phil1998n.raidboard.domain.ContainerStats
import io.github.phil1998n.raidboard.domain.PluginAnswer
import io.github.phil1998n.raidboard.domain.PluginCommand
import io.github.phil1998n.raidboard.domain.ShareExport
import io.github.phil1998n.raidboard.domain.ShareSettings
import io.github.phil1998n.raidboard.domain.SmartReport
import io.github.phil1998n.raidboard.domain.UnencryptedConsent
import io.github.phil1998n.raidboard.domain.UpsStatus
import io.github.phil1998n.raidboard.domain.WebAdmin
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.timeout
import kotlinx.coroutines.flow.transform
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** Wo ein gemerktes root-Passwort liegt. */
interface PasswordStore {
    suspend fun read(): String?
    suspend fun write(password: String?)

    object None : PasswordStore {
        override suspend fun read(): String? = null
        override suspend fun write(password: String?) = Unit
    }
}

/**
 * Sitzung an der Weboberfläche von Unraid 7.4. [connect] liefert den Zugang zur erreichbaren Adresse, samt derselben
 * Prüfung von Zertifikat und Netz wie bei der API. Das Sitzungscookie bleibt im Speicher und gilt je Adresse, über http
 * außerdem nur in dem Netz der Anmeldung. Ein Vorgang behält den Zugang, mit dem er begann, und bricht ab, wenn das Netz
 * wechselt.
 */
class WebSession(
    private val connect: suspend () -> ServerHttpClient,
    private val passwords: PasswordStore = PasswordStore.None,
    private val isViewOnly: () -> Boolean = { false },
    private val statsTimeout: Duration = 20.seconds,
    /** Zugang zu einer bestimmten Adresse, um die Sitzung dort zu beenden. */
    private val connectTo: suspend (url: String) -> ServerHttpClient? = { url -> connect().takeIf { it.address.url == url } },
) : WebAdmin {
    private class Page(val status: Int, val body: String)

    private class Session(val cookie: String, val network: Int)

    private val signingIn = Mutex()
    @Volatile private var sessions: Map<String, Session> = emptyMap()
    /** Bis dahin (nach [System.nanoTime]) meldet sich die App nicht von selbst an. */
    private var blockedUntil: Long? = null
    private val signedInState = MutableStateFlow(false)
    override val signedIn: StateFlow<Boolean> = signedInState.asStateFlow()

    override suspend fun address(): UnencryptedConsent = connect().consent

    override suspend fun signIn(password: String, remember: Boolean, allowUnencrypted: UnencryptedConsent?) = signingIn.withLock {
        val http = connect()
        if (!http.address.isEncrypted && http.consent != allowUnencrypted) throw ApiFailure.PasswordUnencrypted()
        http.signIn(password)
        passwords.write(password.takeIf { remember && http.address.isEncrypted })
    }

    override suspend fun requireSignIn() {
        requireControl()
        token(signedInHttp())
    }

    override suspend fun signOut() = signingIn.withLock {
        passwords.write(null)
        endSessions()
    }

    /** Beendet offene Sitzungen auf dem Server. */
    suspend fun close() = signingIn.withLock { endSessions() }

    /** An jeder Adresse einzeln. Ist eine gerade nicht zu erreichen, läuft die Sitzung dort von selbst ab. */
    private suspend fun endSessions() {
        val open = sessions
        sessions = emptyMap()
        signedInState.value = false
        coroutineScope {
            open.forEach { (url, session) ->
                launch {
                    withTimeoutOrNull(SIGN_OUT_TIMEOUT) {
                        try {
                            val http = connectTo(url) ?: return@withTimeoutOrNull
                            if (session.isFor(http)) http.send(Request.Builder().url("$url/logout").header("Cookie", session.cookie).build(), isAction = false)
                        } catch (_: ApiFailure) {
                        }
                    }
                }
            }
        }
    }

    private fun Session.isFor(http: ServerHttpClient) = http.address.isEncrypted || network == http.network

    /** Das Cookie für genau diesen Zugang. Eine Sitzung aus einem anderen Netz zählt über http nicht. */
    private fun cookieFor(http: ServerHttpClient): String? = sessions[http.address.url]?.takeIf { it.isFor(http) }?.cookie

    private val ServerHttpClient.consent get() = UnencryptedConsent(address, network)

    override suspend fun browserSession(): BrowserSession {
        requireControl()
        // Der Abruf stellt sicher, dass die Sitzung auf dem Server noch gilt.
        val http = signedInHttp()
        token(http)
        val cookie = cookieFor(http) ?: throw ApiFailure.SignInRequired()
        return BrowserSession(http.address, cookie, http.network, if (http.address.isEncrypted) null else http::connectPlain)
    }

    override suspend fun download(url: String, target: OutputStream) {
        requireControl()
        val http = signedInHttp()
        val source = url.toHttpUrlOrNull()?.takeIf { ServerUrl.baseOf(it) == http.address.url } ?: throw ApiFailure.Unsupported("download")
        val request = Request.Builder().url(source).header("Cookie", cookieFor(http).orEmpty()).build()
        try {
            runInterruptible(Dispatchers.IO) {
                http.queries.newCall(request).execute().use { response ->
                    if (response.code in 300..399) throw ApiFailure.SignInRequired()
                    if (!response.isSuccessful) throw failureForStatus(response.code) ?: ApiFailure.ServerError("HTTP ${response.code}")
                    response.body.byteStream().copyTo(target)
                }
            }
        } catch (e: IOException) {
            throw http.toFailure(e, false)
        }
    }

    @OptIn(FlowPreview::class)
    override fun containerStats(): Flow<Pair<String, ContainerStats>> = flow {
        requireControl()
        val http = signedInHttp()
        // Erst der Abruf der Docker-Seite startet auf dem Server die Messung. Sie endet von selbst, wenn niemand mehr zuhört.
        get(http, "${http.address.url}/Docker".toHttpUrl())
        // Die erste Nachricht ist die zuletzt gespeicherte und kann Stunden alt sein.
        emitAll(messages(http, "dockerload").drop(1))
    }.timeout(statsTimeout).catch { throw if (it is TimeoutCancellationException) ApiFailure.NoStats() else it }
        .transform { message -> message.lineSequence().mapNotNull(::parseDockerLoad).forEach { emit(it) } }
        .flowOn(Dispatchers.IO)

    /** Nachrichten eines Kanals, über den die Weboberfläche ihre Seiten aktuell hält. */
    private fun messages(http: ServerHttpClient, channel: String): Flow<String> = callbackFlow {
        val request = Request.Builder().url("${http.address.url}/sub/$channel").header("Cookie", cookieFor(http).orEmpty()).build()
        val socket = http.queries.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                trySend(text)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                close(ApiFailure.Unreachable())
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                close((t as? IOException)?.let { http.toFailure(it, isAction = false) } ?: ApiFailure.Unreachable())
            }
        })
        awaitClose { socket.cancel() }
    }

    override suspend fun reboot() = power("reboot")
    override suspend fun shutDown() = power("shutdown")

    override suspend fun checkForUpdates() {
        post("/plugins/dynamix.docker.manager/include/DockerUpdate.php", emptyMap())
    }

    override suspend fun moverRunning(): Boolean? {
        requireControl()
        val http = signedInHttp()
        val page = get(http, "${http.address.url}/Settings/MoverSettings".toHttpUrl())
        return withContext(Dispatchers.Default) { parseMoverRunning(page) }
    }

    override suspend fun startMover() {
        if (moverRunning() != false) throw ApiFailure.MoverUnavailable()
        post("/update.htm", mapOf("cmdStartMover" to "Move"))
    }

    override suspend fun spin(disk: String?, up: Boolean) {
        val action = if (up) "up" else "down"
        // So ruft es die Hauptseite auf. Ohne Namen steht die Richtung im Feld für das Gerät.
        post(
            "/webGui/include/ToggleState.php",
            if (disk == null) mapOf("device" to action) else mapOf("device" to "Device", "name" to disk, "action" to action),
        )
    }

    override suspend fun smart(disk: String, device: String): SmartReport {
        suspend fun table(command: String) = post(
            "/webGui/include/SmartInfo.php", mapOf("cmd" to command, "port" to device, "name" to disk), isAction = false,
        )
        val attributes = table("attributes")
        val report = withContext(Dispatchers.Default) { parseSmart(attributes, "") }
        // Nur die Frage nach den Werten lässt schlafende Platten sicher in Ruhe. Die nach dem Modell stellt Unraid auch dann.
        if (report.attributes.isEmpty()) return report
        val identity = table("identify")
        return withContext(Dispatchers.Default) { parseSmart(attributes, identity) }
    }

    override suspend fun nutUps(): UpsStatus? {
        requireControl()
        val http = signedInHttp()
        // Die Datei, die das Plugin sonst zum Herunterladen anbietet: alle Werte als Text.
        return parseNut(get(http, "${http.address.url}/plugins/nut-dw/include/nut_status.php?diagsave=true".toHttpUrl()))
    }

    private suspend fun power(command: String) {
        post("/webGui/include/Boot.php", mapOf("cmd" to command))
    }

    override suspend fun share(name: String): ShareSettings = readShare(name) ?: throw ApiFailure.NotApplied()

    override suspend fun saveShare(original: ShareSettings?, changed: ShareSettings) {
        if (readShare(original?.name ?: changed.name) != original) throw ApiFailure.ChangedMeanwhile()
        post("/update.htm", changed.toForm(isNew = original == null))
        confirm { readShare(changed.name) == changed }
    }

    private suspend fun readShare(name: String) = readIni("/webGui/include/ShareData.php", "name" to name)?.toShareSettings()

    override suspend fun shareExport(name: String): ShareExport? = readIni(EXPORT, "protocol" to "smb", "name" to name)?.toShareExport()

    override suspend fun saveShareExport(name: String, original: ShareExport, changed: ShareExport) {
        if (shareExport(name) != original) throw ApiFailure.ChangedMeanwhile()
        post("/update.htm", changed.toForm(name))
        confirm { shareExport(name) == changed }
    }

    /** `/update.htm` meldet auch dann Erfolg, wenn Unraid etwas ablehnt. Deshalb zählt nur, was danach gespeichert ist. */
    private suspend fun confirm(applied: suspend () -> Boolean) {
        repeat(CONFIRM_ATTEMPTS) { attempt ->
            if (attempt > 0) delay(700.milliseconds)
            if (applied()) return
        }
        throw ApiFailure.NotApplied()
    }

    /** Einen Abschnitt aus Unraids Zustandsdateien. `null`, wenn es ihn nicht gibt. */
    private suspend fun readIni(path: String, vararg query: Pair<String, String>): Map<String, String>? {
        val http = signedInHttp()
        val url = "${http.address.url}$path".toHttpUrl().newBuilder().apply { query.forEach { (key, value) -> addQueryParameter(key, value) } }.build()
        val body = get(http, url)
        val json = runCatching { Json.parseToJsonElement(body) }.getOrNull() ?: throw ApiFailure.Unsupported(path)
        return (json as? JsonObject)?.mapValues { (_, value) -> (value as? JsonPrimitive)?.content.orEmpty() }
    }

    /** Schickt eine Änderung genau einmal. Der Schutzschlüssel wird vorher frisch gelesen und prüft zugleich die Sitzung. */
    private suspend fun post(path: String, fields: Map<String, String>, isAction: Boolean = true): String {
        val page = submit(path, isAction) { fields }
        if (page.status != 200) throw failureForStatus(page.status) ?: ApiFailure.ServerError("HTTP ${page.status}")
        return page.body
    }

    private suspend fun submit(path: String, isAction: Boolean, fields: (token: String) -> Map<String, String>): Page {
        requireControl()
        val http = signedInHttp()
        val token = token(http)
        val form = FormBody.Builder().apply { fields(token).forEach { (key, value) -> add(key, value) } }.add("csrf_token", token).build()
        return http.send(
            Request.Builder().url("${http.address.url}$path").header("Cookie", cookieFor(http).orEmpty()).post(form).build(),
            isAction,
        )
    }

    override suspend fun plugin(command: PluginCommand): PluginAnswer {
        // Das Plugin prüft den Schutzschlüssel selbst noch einmal, Unraid reicht ihm sein eigenes Feld nicht weiter.
        val page = submit("/plugins/raidboard/include/action.php", isAction = true) { token -> command.toForm() + ("raidboard_token" to token) }
        return when (page.status) {
            200, 400, 403, 500, 503 -> parsePluginAnswer(page.body)
            404 -> throw ApiFailure.PluginRefused("missing")
            in 300..399 -> throw ApiFailure.SignInRequired()
            else -> throw failureForStatus(page.status) ?: ApiFailure.ServerError("HTTP ${page.status}")
        }
    }

    private fun requireControl() {
        if (isViewOnly()) throw ApiFailure.MissingPermission()
    }

    private suspend fun token(http: ServerHttpClient): String =
        TOKEN.find(get(http, "${http.address.url}/Tools".toHttpUrl()))?.groupValues?.get(1) ?: throw ApiFailure.Unsupported("csrf_token")

    /** Liest eine Seite und meldet sich mit gemerktem Passwort höchstens einmal neu an, wenn die Sitzung abgelaufen ist. */
    private suspend fun get(http: ServerHttpClient, url: HttpUrl): String {
        repeat(2) {
            val cookie = cookieFor(http).orEmpty()
            val page = http.send(Request.Builder().url(url).header("Cookie", cookie).build(), isAction = false)
            if (page.status == 200) return page.body
            failureForStatus(page.status)?.takeIf { page.status !in 300..399 && page.status != 401 }?.let { throw it }
            signInAgain(http, expired = cookie)
        }
        throw ApiFailure.SignInRequired()
    }

    private suspend fun signedInHttp(): ServerHttpClient {
        val http = connect()
        if (cookieFor(http) == null) signInAgain(http, expired = null)
        return http
    }

    private suspend fun signInAgain(http: ServerHttpClient, expired: String?) = signingIn.withLock {
        val current = cookieFor(http)
        if (current != null && current != expired) return@withLock
        sessions = sessions - http.address.url
        signedInState.value = sessions.isNotEmpty()
        val password = passwords.read()?.takeIf { http.address.isEncrypted } ?: throw ApiFailure.SignInRequired()
        // Die Auslastung verbindet sich laufend neu. Jeder Versuch während der Sperre könnte sie verlängern.
        if (blockedUntil?.let { System.nanoTime() - it < 0 } == true) throw ApiFailure.SignInBlocked()
        try {
            http.signIn(password)
        } catch (e: ApiFailure.SignInBlocked) {
            blockedUntil = System.nanoTime() + BLOCK_NANOS
            throw e
        } catch (e: ApiFailure.PasswordRejected) {
            // Nicht noch einmal versuchen: Nach dem dritten Mal sperrt Unraid auch das richtige Passwort aus.
            passwords.write(null)
            throw e
        }
    }

    private suspend fun ServerHttpClient.signIn(password: String) {
        var cookie: String? = null
        val page = send(
            Request.Builder().url("${address.url}/login")
                .post(FormBody.Builder().add("username", "root").add("password", password).build()).build(),
            isAction = false, client = signInClient(),
        ) { response ->
            // Unraid vergibt die Sitzung zweimal, erst die letzte Kennung gilt.
            cookie = response.headers("Set-Cookie").map { it.substringBefore(';').trim() }.lastOrNull { it.startsWith("unraid_") }
        }
        when {
            page.status in 300..399 -> {
                sessions = sessions + (address.url to Session(cookie ?: throw ApiFailure.Unsupported("cookie"), network))
                signedInState.value = true
                blockedUntil = null
            }
            page.status != 200 -> throw failureForStatus(page.status) ?: ApiFailure.ServerError("HTTP ${page.status}")
            "id=\"countdown\"" in page.body -> throw ApiFailure.SignInBlocked()
            "name=\"password\"" in page.body -> throw ApiFailure.PasswordRejected()
            else -> throw ApiFailure.NotUnraid()
        }
    }

    /** Wiederholt nie von selbst: Jeder Versuch zählt für Unraids Sperre. */
    private fun ServerHttpClient.signInClient() = actions.newBuilder().readTimeout(20, TimeUnit.SECONDS).build()

    private suspend fun ServerHttpClient.send(
        request: Request,
        isAction: Boolean,
        client: okhttp3.OkHttpClient = if (isAction) actions else queries,
        inspect: (Response) -> Unit = {},
    ): Page = try {
        runInterruptible(Dispatchers.IO) {
            client.newCall(request).execute().use { response ->
                // Eine Umleitung zu einem anderen Server ist keine Anmeldeseite.
                val target = response.header("Location")?.let(request.url::resolve)?.let(ServerUrl::baseOf)
                if (target != null && target != address.url) throw ApiFailure.Redirected(target)
                inspect(response)
                Page(response.code, response.peekBody(MAX_BODY).string())
            }
        }
    } catch (e: IOException) {
        throw toFailure(e, isAction)
    }

    private companion object {
        const val EXPORT = "/webGui/include/ProtocolData.php"
        const val MAX_BODY = 4L * 1024 * 1024
        const val CONFIRM_ATTEMPTS = 6
        val SIGN_OUT_TIMEOUT = 10.seconds
        val BLOCK_NANOS = TimeUnit.MINUTES.toNanos(15)
        val TOKEN = Regex("""csrf_token\s*=\s*["']([0-9A-Za-z]+)["']""")
    }
}

/** Eine Zeile wie `0123456789ab;7.50%;1.5GiB / 62.7GiB`. `null` bei allem anderen, etwa einer Fehlermeldung von Docker. */
internal fun parseDockerLoad(line: String): Pair<String, ContainerStats>? {
    val (id, cpu, memory) = line.trim().split(';').takeIf { it.size == 3 } ?: return null
    val percent = cpu.removeSuffix("%").toDoubleOrNull() ?: return null
    val used = parseMemoryUsage(memory.substringBefore('/')) ?: return null
    val limit = parseMemoryUsage(memory.substringAfter('/', ""))?.takeIf { it > 0 }
    return id to ContainerStats(percent, used, if (limit == null) 0.0 else used * 100.0 / limit)
}

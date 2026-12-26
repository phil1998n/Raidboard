// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.api

import com.apollographql.apollo.ApolloClient
import com.apollographql.apollo.annotations.ApolloExperimental
import com.apollographql.apollo.api.ApolloResponse
import com.apollographql.apollo.api.Mutation
import com.apollographql.apollo.api.Operation
import com.apollographql.apollo.api.Query
import com.apollographql.apollo.exception.ApolloException
import com.apollographql.apollo.exception.ApolloHttpException
import com.apollographql.apollo.network.okHttpClient
import com.apollographql.apollo.network.websocket.GraphQLWsProtocol
import com.apollographql.apollo.network.websocket.WebSocketEngine
import com.apollographql.apollo.network.websocket.WebSocketNetworkTransport
import io.github.phil1998n.raidboard.data.net.ServerHttpClient
import io.github.phil1998n.raidboard.data.net.ServerProbe
import io.github.phil1998n.raidboard.data.net.ServerUrl
import io.github.phil1998n.raidboard.data.net.failureForGraphQlError
import io.github.phil1998n.raidboard.data.net.failureForStatus
import io.github.phil1998n.raidboard.data.net.toFailure
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Permissions
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.ServerIdentity
import io.github.phil1998n.raidboard.domain.UnencryptedConsent
import io.github.phil1998n.raidboard.domain.UnraidApi
import io.github.phil1998n.raidboard.graphql.*
import io.github.phil1998n.raidboard.graphql.type.ArrayStateInputState
import io.github.phil1998n.raidboard.graphql.type.NotificationType
import java.io.IOException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.timeout
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl

/** Spricht mit einem echten Unraid-Server und wählt selbst zwischen lokaler und entfernter Adresse. */
class GraphQlUnraidApi(
    server: Server,
    /** Zählt bei jedem Netzwechsel hoch. Danach kann unter derselben Adresse ein anderes Gerät stehen. */
    private val networkGeneration: () -> Int = { 0 },
    /** Nur in diesem Netz darf etwas über http hinaus. `null` heißt: in jedem, in dem die Adresse wie eine Unraid-API antwortet. */
    private val onlyInNetwork: Int? = null,
    /** Unraid meldet sonst zweimal je Sekunde. */
    private val statsTimeout: Duration = 10.seconds,
) : UnraidApi {
    /** Zugang in einem bestimmten Netz. Über http wird er nach jedem Wechsel neu geprüft und neu angelegt. */
    private class Access(val http: ServerHttpClient, val queries: ApolloClient, val actions: ApolloClient) {
        @Volatile var checked = http.address.isEncrypted
    }

    private class Endpoint(val address: ServerAddress, @Volatile var access: Access) {
        val checking = Mutex()
    }

    private data class Active(val endpoint: Endpoint, val generation: Int)

    private val hasKey = server.apiKey != null
    private val apiKey = server.apiKey.orEmpty()
    private val endpoints = server.addresses.map { Endpoint(it, access(it)) }

    private fun access(address: ServerAddress): Access {
        val http = ServerHttpClient(address, networkGeneration)
        fun client(okHttp: okhttp3.OkHttpClient) = ApolloClient.Builder()
            .serverUrl("${address.url}/graphql")
            .okHttpClient(okHttp)
            .addHttpHeader("x-api-key", apiKey)
            .httpExposeErrorBody(true)
            .subscriptionNetworkTransport(
                WebSocketNetworkTransport.Builder()
                    .serverUrl("${address.url}/graphql")
                    .webSocketEngine(WebSocketEngine(okHttp))
                    .wsProtocol(GraphQLWsProtocol { mapOf("x-api-key" to apiKey) })
                    .build(),
            )
            .build()
        return Access(http, client(http.queries), client(http.actions))
    }

    private val probe = ServerProbe()
    @Volatile private var lastWorking: Active? = null
    @Volatile private var apiVersion: ApiVersion? = null
    @Volatile private var basicContainersOnly = false
    @Volatile private var limitsRead = false
    @Volatile private var limits: TemperatureLimitsQuery.Display? = null

    /** Nach einem Netzwechsel wird wieder zuerst die lokale Adresse versucht. */
    private val active: Endpoint? get() = lastWorking?.takeIf { it.generation == networkGeneration() }?.endpoint

    /** Die Adresse, die zuletzt geantwortet hat. `null`, wenn die letzte Abfrage an allen Adressen scheiterte. */
    val answeredBy: ServerAddress? get() = lastWorking?.endpoint?.address

    /**
     * Darf von jedem Thread kommen, auch aus einer abgebrochenen Coroutine. Das Schließen von TLS-Verbindungen
     * sendet noch Daten, und das verbietet Android auf dem Haupt-Thread.
     */
    fun close() {
        CoroutineScope(Dispatchers.IO).launch {
            endpoints.map { it.access }.forEach {
                it.queries.close()
                it.actions.close()
                it.http.queries.connectionPool.evictAll()
            }
        }
    }

    override suspend fun identity(): ServerIdentity {
        val info = query(IdentityQuery()).info
        apiVersion = ApiVersion.parse(info.versions.core.api)
        return ServerIdentity(info.os.hostname, info.versions.core.unraid, info.versions.core.api)
    }

    override suspend fun permissions(): Permissions = query(MeQuery()).toDomain()

    override suspend fun system() = query(SystemQuery()).toDomain().also {
        apiVersion = ApiVersion.parse(it.apiVersion)
    }

    override suspend fun temperatures() =
        if (knownApiVersion().let { it != null && it >= ApiVersion.SAFE_TEMPERATURES }) {
            query(TemperaturesQuery()).toDomain()
        } else {
            null
        }

    override suspend fun storage() = query(ArrayQuery()).toDomain().withLimits(temperatureLimits())

    /** Die Grenzwerte ändern sich selten. Fehlen sie, bleibt der Speicherbereich trotzdem nutzbar. */
    private suspend fun temperatureLimits(): TemperatureLimitsQuery.Display? {
        if (!limitsRead) {
            limits = try {
                query(TemperatureLimitsQuery()).display
            } catch (_: ApiFailure) {
                null
            }
            limitsRead = true
        }
        return limits
    }

    @OptIn(FlowPreview::class)
    override fun containerStats() = flow {
        val endpoint = endpoint().ready()
        endpoint.queries.subscription(ContainerStatsSubscription()).toFlow().collect { response ->
            response.exception?.let { throw endpoint.http.translate(it, isAction = false) }
            response.errors?.firstOrNull()?.let {
                throw failureForGraphQlError(it.message, it.extensions?.get("code") as? String)
            }
            response.data?.let { emit(it.toDomain()) }
        }
    }.timeout(statsTimeout).catch { throw if (it is TimeoutCancellationException) ApiFailure.NoStats() else it }.flowOn(Dispatchers.IO)

    override suspend fun parityHistory() = try {
        query(ParityHistoryQuery()).toDomain()
    } catch (e: ApiFailure.ServerError) {
        // So meldet die API, dass es noch keinen Verlauf gibt.
        if ("history file not found" in e.detail) emptyList() else throw e
    }

    override suspend fun network() = query(NetworkQuery()).toDomain()

    override suspend fun ups() = try {
        query(UpsQuery()).toDomain()
    } catch (_: ApiFailure.ServerError) {
        // Ohne laufenden USV-Dienst antwortet die API mit einem Fehler.
        null
    } catch (_: ApiFailure.MissingPermission) {
        null
    } catch (_: ApiFailure.Unsupported) {
        null
    }

    override suspend fun plugins(): List<String> = try {
        query(PluginsQuery()).installedUnraidPlugins
    } catch (_: ApiFailure.MissingPermission) {
        emptyList()
    } catch (_: ApiFailure.Unsupported) {
        emptyList()
    }

    override suspend fun lastLogLine(file: String): String? = try {
        query(LastLogLineQuery(file)).logFile.content.trim().lines().last().ifEmpty { null }
    } catch (_: ApiFailure.ServerError) {
        null // So meldet die API auch eine fehlende Datei.
    } catch (_: ApiFailure.MissingPermission) {
        null
    } catch (_: ApiFailure.Unsupported) {
        null
    }

    override suspend fun alerts() = query(AlertsQuery(NOTIFICATION_LIMIT)).toDomain()

    override suspend fun shares() = query(SharesQuery()).toDomain()

    override suspend fun containers() =
        if (basicContainersOnly) {
            query(ContainersBasicQuery()).toDomain()
        } else {
            try {
                query(ContainersQuery()).toDomain()
            } catch (_: ApiFailure.Unsupported) {
                basicContainersOnly = true
                query(ContainersBasicQuery()).toDomain()
            }
        }

    override suspend fun containerLogs(id: String, lines: Int) = query(ContainerLogsQuery(id, lines)).toDomain()

    override suspend fun containerSizes() = query(ContainerSizesQuery()).toDomain()

    override suspend fun virtualMachines() = query(VirtualMachinesQuery()).toDomain()

    override suspend fun unreadCounts() = query(NotificationSummaryQuery()).toDomain()

    override suspend fun notifications(archived: Boolean) =
        query(NotificationListQuery(if (archived) NotificationType.ARCHIVE else NotificationType.UNREAD, NOTIFICATION_LIMIT))
            .toDomain()

    override suspend fun run(action: ServerAction) {
        val mutation = action.toMutation()
        // Erst eine Abfrage, damit die Adresse feststeht. Die Aktion selbst geht genau einmal raus.
        val access = endpoint().ready()
        if (action is ServerAction.StartArray && action.password != null && !access.http.address.isEncrypted &&
            action.allowUnencrypted != UnencryptedConsent(access.http.address, access.http.network)
        ) throw ApiFailure.PasswordUnencrypted()
        val succeeded = when (val data = access.execute(mutation)) {
            is CheckForUpdatesMutation.Data -> data.refreshDockerDigests
            is VmStartMutation.Data -> data.vm.start
            is VmStopMutation.Data -> data.vm.stop
            is VmPauseMutation.Data -> data.vm.pause
            is VmResumeMutation.Data -> data.vm.resume
            is VmRebootMutation.Data -> data.vm.reboot
            is VmForceStopMutation.Data -> data.vm.forceStop
            else -> true
        }
        if (!succeeded) throw ApiFailure.ServerError("false")
    }

    /** Zugang zur Adresse, die gerade antwortet, für die Anmeldung an der Weboberfläche und für SSH. */
    suspend fun http(): ServerHttpClient = endpoint().ready().http

    /** Zugang zu einer bestimmten Adresse des Servers, gleich welche gerade benutzt wird. */
    suspend fun httpAt(url: String): ServerHttpClient? = endpoints.firstOrNull { it.address.url == url }?.ready()?.http

    private suspend fun endpoint(): Endpoint {
        if (!hasKey) throw ApiFailure.KeyUnreadable()
        active?.let { return it }
        query(MeQuery())
        return active ?: throw ApiFailure.Unreachable()
    }

    private suspend fun knownApiVersion(): ApiVersion? {
        if (apiVersion == null) identity()
        return apiVersion
    }

    private suspend fun <D : Query.Data> query(query: Query<D>): D {
        val first = active
        val generation = networkGeneration()
        var failure: ApiFailure? = null
        for (endpoint in listOfNotNull(first) + endpoints.filter { it !== first }) {
            try {
                return endpoint.ready().execute(query).also { lastWorking = Active(endpoint, generation) }
            } catch (e: ApiFailure) {
                if (!e.concernsAddressOnly()) throw e
                if (!endpoint.address.isEncrypted) endpoint.access.checked = false
                // "Nicht erreichbar" ist die am wenigsten hilfreiche Meldung.
                if (failure == null || failure is ApiFailure.Unreachable) failure = e
            }
        }
        lastWorking = null
        throw failure ?: ApiFailure.Unreachable()
    }

    /** Unterwegs kann unter der lokalen Adresse ein fremdes Gerät antworten. Dann lohnt die nächste Adresse. */
    private fun ApiFailure.concernsAddressOnly() = when (this) {
        is ApiFailure.Unreachable, is ApiFailure.Timeout, is ApiFailure.TlsFailed, is ApiFailure.NotUnraid,
        is ApiFailure.UnencryptedPublicAddress, is ApiFailure.Redirected, is ApiFailure.CertificateUntrusted, is ApiFailure.CertificateChanged,
        -> true
        else -> false
    }

    /**
     * HTTP beweist nicht, wer antwortet. Bevor der Schlüssel offen übertragen wird, muss die Adresse in diesem
     * Netz wie eine Unraid-API antworten. Der Zugang verbindet sich danach nur noch in diesem Netz. Gegen ein Gerät,
     * das sich gezielt als Unraid ausgibt, hilft nur HTTPS.
     */
    private suspend fun Endpoint.ready(): Access {
        fun Access.isReady() = address.isEncrypted || checked && http.network == networkGeneration()
        if (!hasKey) throw ApiFailure.KeyUnreadable()
        access.takeIf { it.isReady() }?.let { return it }
        return checking.withLock {
            access.takeIf { it.isReady() }?.let { return it }
            // Zuerst anlegen: Wechselt das Netz während der Prüfung, gilt sie nicht für das neue.
            val next = access.takeIf { it.http.network == networkGeneration() } ?: access(address)
            if (onlyInNetwork != null && next.http.network != onlyInNetwork) throw ApiFailure.Unreachable()
            probe.check(address)
            next.checked = true
            if (next !== access) {
                val old = access
                access = next
                withContext(Dispatchers.IO) { old.http.queries.connectionPool.evictAll() }
            }
            next
        }
    }

    /** Läuft ganz abseits des Haupt-Threads: Apollo liest den Inhalt von Fehlerantworten erst beim Aufrufer. */
    @OptIn(ApolloExperimental::class)
    private suspend fun <D : Operation.Data> Access.execute(operation: Operation<D>): D = withContext(Dispatchers.IO) {
        if (!hasKey) throw ApiFailure.KeyUnreadable()
        val isAction = operation is Mutation<*>
        @Suppress("UNCHECKED_CAST")
        val response = when (operation) {
            is ContainerSizesQuery -> actions.query(operation).execute()
            is Query<*> -> queries.query(operation).execute()
            is Mutation<*> -> actions.mutation(operation).execute()
            else -> error("unsupported operation")
        } as ApolloResponse<D>

        response.exception?.let { throw http.translate(it, isAction) }
        val firstError = response.errors?.firstOrNull()
        val data = response.data
        // Teilantworten sind bei Abfragen brauchbar, bei Aktionen zählt jeder Fehler.
        if (data == null || (isAction && firstError != null)) {
            throw firstError
                ?.let { failureForGraphQlError(it.message, it.extensions?.get("code") as? String) }
                ?: ApiFailure.NotUnraid()
        }
        if (firstError != null && data.isHollow()) {
            throw failureForGraphQlError(firstError.message, firstError.extensions?.get("code") as? String)
        }
        data
    }

    /** Der Server meldete einen Fehler, und der abgefragte Dienst fehlt in der Antwort ganz. */
    private fun Operation.Data.isHollow(): Boolean = when (this) {
        is ContainersQuery.Data -> docker == null
        is ContainersBasicQuery.Data -> docker == null
        is ContainerLogsQuery.Data -> docker == null
        is ContainerSizesQuery.Data -> docker == null
        is VirtualMachinesQuery.Data -> vms?.domains == null
        else -> false
    }

    private fun ServerHttpClient.translate(error: ApolloException, isAction: Boolean): ApiFailure {
        if (error is ApolloHttpException) {
            val body = error.body?.use { it.readUtf8() }.orEmpty()
            if (error.statusCode in 300..399) {
                val location = error.headers.firstOrNull { it.name.equals("Location", ignoreCase = true) }?.value
                val target = location?.let { "${address.url}/graphql".toHttpUrl().resolve(it) }?.let(ServerUrl::baseOf)
                return if (target == null || target == address.url) ApiFailure.NotUnraid() else ApiFailure.Redirected(target)
            }
            return graphQlFailureIn(body) ?: failureForStatus(error.statusCode) ?: ApiFailure.NotUnraid()
        }
        val io = generateSequence<Throwable>(error) { it.cause }.take(10).filterIsInstance<IOException>().firstOrNull()
        return when {
            io != null -> toFailure(io, isAction)
            isAction -> ApiFailure.OutcomeUnknown(error)
            // Antwort war kein passendes JSON, etwa eine HTML-Seite.
            else -> ApiFailure.NotUnraid()
        }
    }

    private fun graphQlFailureIn(body: String): ApiFailure? {
        val json = runCatching { Json.parseToJsonElement(body) }.getOrNull() as? JsonObject ?: return null
        val error = (json["errors"] as? JsonArray)?.firstOrNull() as? JsonObject ?: return null
        val message = (error["message"] as? JsonPrimitive)?.contentOrNull ?: return null
        val code = ((error["extensions"] as? JsonObject)?.get("code") as? JsonPrimitive)?.contentOrNull
        return failureForGraphQlError(message, code)
    }

    private fun ServerAction.toMutation(): Mutation<*> = when (this) {
        is ServerAction.StartArray -> password?.let(::StartEncryptedArrayMutation) ?: SetArrayStateMutation(ArrayStateInputState.START)
        ServerAction.StopArray -> SetArrayStateMutation(ArrayStateInputState.STOP)
        is ServerAction.PowerAction, is ServerAction.ContainerBatch, ServerAction.StartMover, is ServerAction.SpinDisk, is ServerAction.SpinAllDisks -> throw ApiFailure.Unsupported()
        is ServerAction.StartParityCheck -> ParityStartMutation(correct)
        ServerAction.PauseParityCheck -> ParityPauseMutation()
        ServerAction.ResumeParityCheck -> ParityResumeMutation()
        ServerAction.CancelParityCheck -> ParityCancelMutation()
        is ServerAction.ContainerAction -> when (kind) {
            ServerAction.ContainerAction.Kind.START -> ContainerStartMutation(id)
            ServerAction.ContainerAction.Kind.STOP -> ContainerStopMutation(id)
            ServerAction.ContainerAction.Kind.RESTART -> ContainerRestartMutation(id)
            ServerAction.ContainerAction.Kind.PAUSE -> ContainerPauseMutation(id)
            ServerAction.ContainerAction.Kind.RESUME -> ContainerUnpauseMutation(id)
            ServerAction.ContainerAction.Kind.UPDATE -> ContainerUpdateMutation(id)
        }
        ServerAction.CheckForUpdates -> CheckForUpdatesMutation()
        ServerAction.UpdateAllContainers -> ContainerUpdateAllMutation()
        is ServerAction.VmAction -> when (kind) {
            ServerAction.VmAction.Kind.START -> VmStartMutation(id)
            ServerAction.VmAction.Kind.STOP -> VmStopMutation(id)
            ServerAction.VmAction.Kind.PAUSE -> VmPauseMutation(id)
            ServerAction.VmAction.Kind.RESUME -> VmResumeMutation(id)
            ServerAction.VmAction.Kind.REBOOT -> VmRebootMutation(id)
            ServerAction.VmAction.Kind.FORCE_STOP -> VmForceStopMutation(id)
        }
        is ServerAction.ArchiveNotification -> NotificationArchiveMutation(id)
        ServerAction.ArchiveAllNotifications -> NotificationArchiveAllMutation()
    }

    private companion object {
        const val NOTIFICATION_LIMIT = 100
    }
}

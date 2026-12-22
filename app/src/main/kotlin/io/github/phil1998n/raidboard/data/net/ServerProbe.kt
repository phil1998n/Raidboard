package io.github.phil1998n.raidboard.data.net

import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ServerAddress
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Prüft ohne API-Schlüssel, ob unter einer Adresse eine Unraid-API antwortet. */
class ServerProbe {
    /** Kehrt normal zurück, wenn die API da ist, sonst [ApiFailure]. */
    suspend fun check(address: ServerAddress) {
        val http = ServerHttpClient(address)
        val request = Request.Builder()
            .url("${address.url}/graphql")
            .header("Accept", "application/json")
            .post("""{"query":"{__typename}"}""".toRequestBody("application/json".toMediaType()))
            .build()
        try {
            runInterruptible(Dispatchers.IO) {
                http.queries.newCall(request).execute().use { response ->
                    if (response.isRedirect) {
                        val target = response.header("Location")?.let(request.url::resolve)
                        val base = target?.let(ServerUrl::baseOf)
                        // Eine Umleitung auf denselben Server führt zur Anmeldeseite: Die API fehlt dort.
                        throw if (base == null || base == address.url) ApiFailure.NotUnraid()
                        else ApiFailure.Redirected(base)
                    }
                    if (response.code == 429) throw ApiFailure.RateLimited()
                    val body = response.peekBody(MAX_BODY).string()
                    // Ohne Schlüssel antwortet die API mit einem JSON-Fehler. Auch das beweist, dass sie da ist.
                    if (!isGraphQlAnswer(body)) throw ApiFailure.NotUnraid()
                }
            }
        } catch (e: IOException) {
            throw http.toFailure(e, isAction = false)
        } finally {
            http.queries.connectionPool.evictAll()
        }
    }

    private fun isGraphQlAnswer(body: String): Boolean {
        val json = runCatching { Json.parseToJsonElement(body) }.getOrNull() as? JsonObject ?: return false
        return "data" in json || "errors" in json || "error" in json
    }

    private companion object {
        const val MAX_BODY = 64L * 1024
    }
}

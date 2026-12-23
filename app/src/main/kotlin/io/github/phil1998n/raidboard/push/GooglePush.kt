// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.push

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ApiFailure.PushUnavailable.Reason
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Der Zustelldienst auf dem Handy. */
interface PushProvider {
    /** Meldet [token] für Nachrichten an, die mit [serverKey] unterschrieben sind. Liefert die Adresse, an die der Server sie schickt. */
    suspend fun register(token: String, serverKey: String): String

    suspend fun unregister(token: String, serverKey: String)
}

/**
 * Meldet das Handy über die vorhandenen Google-Play-Dienste für Web Push an. Dafür braucht Raidboard weder ein Konto bei
 * Firebase noch Googles Bibliothek, nur dieses kleine Protokoll zwischen App und Play-Diensten. Sein Ablauf ist aus
 * `embedded-fcm-distributor` von UnifiedPush (Apache-Lizenz 2.0) abgelesen.
 */
class GooglePush(private val context: Context) : PushProvider {
    private val serviceIntent = Intent("com.google.android.c2dm.intent.REGISTER").setPackage(GOOGLE)

    private val version: Int by lazy {
        @Suppress("DEPRECATION")
        try {
            context.packageManager.getPackageInfo(GOOGLE, 0).versionCode
        } catch (_: PackageManager.NameNotFoundException) {
            0
        }
    }

    override suspend fun register(token: String, serverKey: String): String {
        val answer = request(token, serverKey, "0:$token") ?: throw ApiFailure.PushUnavailable(Reason.REFUSED)
        return ENDPOINT + (registeredToken(answer) ?: throw ApiFailure.PushUnavailable(Reason.REFUSED))
    }

    override suspend fun unregister(token: String, serverKey: String) {
        request(token, serverKey, "2:$token") { putString("delete", "1") }
    }

    private suspend fun request(token: String, serverKey: String, id: String, more: Bundle.() -> Unit = {}): String? {
        val data = Bundle().apply {
            putString("scope", "GCM")
            listOf("sender", "subscription", "X-subscription").forEach { putString(it, serverKey) }
            listOf("subtype", "X-subtype").forEach { putString(it, SUBTYPE + token) }
            putString("kid", id)
            more()
        }
        return ask(SEND, data, oneWay = false).getBundle("data")?.getString(REGISTRATION)
    }

    /** Bestätigt den Empfang. Sonst stellt Google die Nachricht später noch einmal zu. */
    suspend fun acknowledge(received: Bundle) {
        fun receipt() = Bundle().apply {
            received.getString(MESSAGE_ID)?.let { putString(MESSAGE_ID, it) }
            if (received.containsKey(PRODUCT_ID)) putInt(PRODUCT_ID, received.getInt(PRODUCT_ID))
        }
        try {
            ask(BROADCAST_ACK, receipt().apply { putBoolean("supports_message_handled", true) }, oneWay = true)
            if (version >= VERSION_WITH_RPC_ACK && received.containsKey(MESSAGE_ID)) ask(RPC_ACK, receipt(), oneWay = true)
        } catch (_: ApiFailure.PushUnavailable) {
        }
    }

    /** Eine Frage, eine Antwort. Die Verbindung zu den Play-Diensten besteht nur so lange. */
    private suspend fun ask(what: Int, data: Bundle, oneWay: Boolean): Bundle = withContext(Dispatchers.Main) {
        val answer = CompletableDeferred<Bundle>()
        val replies = Messenger(Handler(Looper.getMainLooper()) { message ->
            if (message.data.getBoolean("unsupported")) answer.completeExceptionally(ApiFailure.PushUnavailable(Reason.REFUSED)) else answer.complete(message.data)
            true
        })
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                try {
                    if (binder.interfaceDescriptor != "android.os.IMessenger") return failed()
                    Messenger(binder).send(
                        Message.obtain().apply {
                            this.what = what
                            arg1 = 1
                            replyTo = replies
                            this.data = Bundle().apply {
                                putBoolean("oneWay", oneWay)
                                putString("pkg", context.packageName)
                                putBundle("data", data)
                            }
                        },
                    )
                } catch (_: RemoteException) {
                    failed()
                }
            }

            override fun onServiceDisconnected(name: ComponentName) = failed()
            override fun onNullBinding(name: ComponentName) = failed()
            override fun onBindingDied(name: ComponentName) = failed()

            private fun failed() {
                answer.completeExceptionally(ApiFailure.PushUnavailable(Reason.NO_ANSWER))
            }
        }
        try {
            val found = try {
                context.bindService(serviceIntent, connection, Context.BIND_AUTO_CREATE)
            } catch (_: SecurityException) {
                false
            }
            if (!found) throw ApiFailure.PushUnavailable(Reason.NO_GOOGLE)
            withTimeoutOrNull(TIMEOUT) { answer.await() } ?: throw ApiFailure.PushUnavailable(Reason.NO_ANSWER)
        } finally {
            // Auch nach einem Fehlschlag nötig, sonst hält Android die Verbindung offen.
            runCatching { context.unbindService(connection) }
        }
    }

    companion object {
        private const val GOOGLE = "com.google.android.gms"
        private const val ENDPOINT = "https://fcm.googleapis.com/fcm/send/"
        private const val SEND = 1
        private const val BROADCAST_ACK = 2
        private const val RPC_ACK = 3
        private const val VERSION_WITH_RPC_ACK = 233700000
        private const val MESSAGE_ID = "google.message_id"
        private const val PRODUCT_ID = "google.product_id"
        private val TIMEOUT = 10.seconds
        internal const val REGISTRATION = "registration_id"
        internal const val SUBTYPE = "wp:"

        /** Google antwortet mit `kid:token:adresse`. */
        internal fun registeredToken(answer: String): String? = answer.split(':', limit = 3).getOrNull(2)?.takeIf { TOKEN.matches(it) }

        /** Neue Adresse, die Google von sich aus vergeben hat. */
        internal fun movedTo(answer: String): Pair<String, String>? {
            val address = registeredToken(answer) ?: return null
            return answer.split(':', limit = 3)[1] to ENDPOINT + address
        }

        private val TOKEN = Regex("[A-Za-z0-9:_-]{20,1000}")
    }
}

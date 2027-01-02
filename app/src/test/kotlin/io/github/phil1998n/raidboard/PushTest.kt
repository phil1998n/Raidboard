// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.push.*
import java.io.File
import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.interfaces.ECPublicKey
import java.security.spec.*
import java.time.Instant
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

/** Sofortmeldungen: Verschlüsselung, An- und Abmelden, und dass eine Nachricht nie mehr tut, als angezeigt zu werden. */
@RunWith(AndroidJUnit4::class)
class PushTest {
    @get:Rule val folder = TemporaryFolder()
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val unraid = FakeUnraid().apply { server.start() }
    private val google = FakeGoogle()
    private val file by lazy { File(folder.root, "push.json") }
    private lateinit var container: AppContainer
    private lateinit var push: Push
    private lateinit var server: Server
    private lateinit var connection: ServerConnection
    private var serverKey = "BM96Z9hht2Q614"

    private class FakeGoogle : PushProvider {
        val registered = mutableMapOf<String, String>()
        var failure: ApiFailure? = null
        override suspend fun register(token: String, serverKey: String): String {
            failure?.let { throw it }
            registered[token] = serverKey
            return "https://fcm.googleapis.com/fcm/send/$token"
        }

        override suspend fun unregister(token: String, serverKey: String) {
            registered -= token
        }
    }

    @Before fun start() = runBlocking {
        unraid.web.plugin = { fields -> if (fields["action"] == "key") """{"ok":true,"key":"$serverKey"}""" else """{"ok":true,"outcome":"sent","status":201}""" }
        container = AppContainer(folder.root, ReversingCipher)
        push = Push(context, container, PushStore(file), ReversingCipher, google)
        server = Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
        container.store.saveServer(server, activate = false)
        connection = ServerConnection(server, container.scope, { false })
        connection.web.signIn(unraid.web.password, remember = false, allowUnencrypted = UnencryptedConsent(server.local, 0))
    }

    @After fun stop() = unraid.close()

    private fun sent(action: String) = unraid.web.changes.map { it.second }.filter { it["action"] == action }
    private suspend fun entry() = PushStore(file).read().servers["1"]
    private fun shown() = manager.activeNotifications.map { it.notification }
    private fun Notification.title() = extras.getCharSequence(Notification.EXTRA_TITLE).toString()
    private fun Notification.text() = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
    private fun String.decoded() = Base64.getUrlDecoder().decode(this)

    private fun message(id: String, subject: String = "Disk 3 is hot", time: Long = 1798063146, more: String = "") =
        """{"v":1,"id":"$id","time":$time,"server":"Tower","level":"alert","event":"Temperature","subject":"$subject","text":"49 C","link":"/Main"$more}"""

    /** Verschlüsselt wie das Plugin mit dem, was sich das Handy dort eingetragen hat. */
    private fun encrypt(text: String, publicKey: ByteArray, auth: ByteArray): ByteArray {
        val parameters = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }.getParameterSpec(ECParameterSpec::class.java)
        val pair = KeyPairGenerator.getInstance("EC").apply { initialize(parameters) }.generateKeyPair()
        val receiver = KeyFactory.getInstance("EC").generatePublic(
            ECPublicKeySpec(ECPoint(BigInteger(1, publicKey.copyOfRange(1, 33)), BigInteger(1, publicKey.copyOfRange(33, 65))), parameters),
        )
        val secret = KeyAgreement.getInstance("ECDH").run { init(pair.private); doPhase(receiver, true); generateSecret() }
        val point = (pair.public as ECPublicKey).w
        fun BigInteger.bytes() = toByteArray().takeLast(32).toByteArray().let { ByteArray(32 - it.size) + it }
        val sender = byteArrayOf(4) + point.affineX.bytes() + point.affineY.bytes()
        fun hmac(key: ByteArray, data: ByteArray) = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }.doFinal(data)
        fun hkdf(salt: ByteArray, key: ByteArray, info: ByteArray, size: Int) = hmac(hmac(salt, key), info + 1).copyOf(size)
        val salt = ByteArray(16) { it.toByte() }
        val material = hkdf(auth, secret, "WebPush: info\u0000".toByteArray() + publicKey + sender, 32)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(
                Cipher.ENCRYPT_MODE, SecretKeySpec(hkdf(salt, material, "Content-Encoding: aes128gcm\u0000".toByteArray(), 16), "AES"),
                GCMParameterSpec(128, hkdf(salt, material, "Content-Encoding: nonce\u0000".toByteArray(), 12)),
            )
        }
        return salt + ByteBuffer.allocate(4).putInt(4096).array() + 65 + sender + cipher.doFinal(text.toByteArray() + 2)
    }

    private suspend fun deliver(text: String) {
        val registration = sent("register").last()
        push.received(entry()!!.token, encrypt(text, registration.getValue("p256dh").decoded(), registration.getValue("auth").decoded()))
    }

    /** Beispiel aus RFC 8291, Anhang A. */
    @Test fun decryptsTheExampleOfTheStandard() {
        val raw = "q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94".decoded()
        val parameters = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }.getParameterSpec(ECParameterSpec::class.java)
        val keys = PushKeys(
            "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4".decoded(),
            KeyFactory.getInstance("EC").generatePrivate(ECPrivateKeySpec(BigInteger(1, raw), parameters)).encoded, "BTBZMqHH6r4Tts7J_aSIgg".decoded(),
        )
        val message = (
            "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPT" +
                "pK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
            ).decoded()
        assertEquals("When I grow up, I want to be a watermelon", decryptPush(message, keys)!!.decodeToString())
        listOf(0, 20, 21, 60, message.lastIndex).forEach { index ->
            assertNull("Byte $index", decryptPush(message.copyOf().also { it[index] = (it[index] + 1).toByte() }, keys))
        }
        listOf(0, 50, 86, 102).forEach { assertNull(decryptPush(message.copyOf(it), keys)) }
        assertNull(decryptPush(message, PushKeys.create()))
    }

    @Test fun connectingTellsTheServerWhereToSend() = runBlocking {
        push.connect(connection, PushLevel.WARNINGS)
        val fields = sent("register").single()
        val entry = entry()!!
        assertEquals("warning" to entry.endpoint, fields["level"] to fields["endpoint"])
        assertEquals("so erkennt sich das Handy im Stand des Plugins", Push.deviceOf(fields.getValue("client")), entry.device)
        assertEquals(serverKey, google.registered[entry.token])
        assertTrue(entry.registered)
        listOf("client", "auth").forEach { assertFalse("$it steht lesbar im Speicher", fields.getValue(it) in file.readText()) }
        // Eine andere Stufe ändert denselben Eintrag, statt ein zweites Handy anzulegen.
        push.connect(connection, PushLevel.ALERTS)
        assertEquals(1, sent("register").map { it["client"] }.distinct().size)
        assertEquals(1, google.registered.size)
        // Ein neu installiertes Plugin hat einen anderen Schlüssel.
        serverKey = "NEU"
        push.connect(connection, PushLevel.ALERTS)
        assertEquals(listOf("NEU"), google.registered.values.toList())
        assertNotEquals(entry.token, entry()!!.token)
    }

    @Test fun nothingRemainsAfterARefusalOrDisconnecting() = runBlocking {
        google.failure = ApiFailure.PushUnavailable(ApiFailure.PushUnavailable.Reason.NO_GOOGLE)
        assertTrue(runCatching { push.connect(connection, PushLevel.ALL) }.isFailure)
        assertNull(entry())
        assertTrue(sent("register").isEmpty())
        google.failure = null
        unraid.web.plugin = { if (it["action"] == "key") """{"ok":true,"key":"K"}""" else """{"ok":false,"error":"too_many"}""" }
        assertEquals("too_many", (runCatching { push.connect(connection, PushLevel.ALL) }.exceptionOrNull() as ApiFailure.PluginRefused).reason)
        assertNull(entry())
        assertTrue(google.registered.isEmpty())
        unraid.web.plugin = { """{"ok":true,"key":"K"}""" }
        push.connect(connection, PushLevel.ALL)
        assertTrue(receiverEnabled())
        push.disconnect(connection)
        assertEquals(sent("register").last()["client"], sent("remove").single()["client"])
        assertTrue(entry() == null && google.registered.isEmpty())
        assertFalse(receiverEnabled())
    }

    private fun receiverEnabled() =
        context.packageManager.getComponentEnabledSetting(ComponentName(context, PushReceiver::class.java)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    @Test fun messagesAreShownOnceAndNothingElseHappens() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        unraid.operations.clear()
        val changes = unraid.web.changes.size
        deliver(message("a", more = ""","action":"reboot""""))
        assertEquals(listOf("Temperature" to "Disk 3 is hot"), shown().map { it.title() to it.text() })
        deliver(message("a"))
        deliver(message("b"))
        assertEquals("dieselbe Meldung unter anderer Kennung", 1, shown().size)
        deliver(message("c", "Disk 4 is hot"))
        assertEquals(2, shown().size)
        assertTrue(unraid.operations.isEmpty())
        assertEquals(changes, unraid.web.changes.size)
        assertFalse("kein Text im Speicher", "is hot" in file.readText())
    }

    @Test fun messagesWaitUntilNotificationsAreAllowed() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        shadowOf(manager).setNotificationsEnabled(false)
        deliver(message("a"))
        deliver(message("a"))
        deliver(message("b", "Disk 4 is hot"))
        deliver(message("t", "Test", more = ""","test":true"""))
        push.showWaiting()
        assertEquals(2, entry()!!.waiting.size)
        assertFalse("kein Text im Speicher", "is hot" in file.readText())
        val time = Instant.ofEpochSecond(1798063146)
        val polled = ServerNotification("n1", "Temperature", "Disk 3 is hot", "49 C", Importance.ALERT, time, archived = false)
        assertEquals("auch die regelmäßige Prüfung hält sie nicht für gezeigt", listOf(polled), push.unseen("1", listOf(polled)))
        shadowOf(manager).setNotificationsEnabled(true)
        push.showWaiting()
        assertEquals(setOf("Disk 3 is hot", "Disk 4 is hot"), shown().map { it.text() }.toSet())
        assertTrue(entry()!!.waiting.isEmpty())
        push.showWaiting()
        deliver(message("a"))
        assertEquals(2, shown().size)
    }

    @Test fun strangersCannotShowAnything() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        val fields = sent("register").single()
        val good = encrypt(message("a"), fields.getValue("p256dh").decoded(), fields.getValue("auth").decoded())
        push.received("anderes-token", good)
        push.received(entry()!!.token, encrypt(message("a"), fields.getValue("p256dh").decoded(), ByteArray(16)))
        push.received(entry()!!.token, "nur Text".toByteArray())
        deliver("kein JSON")
        deliver("""{"v":2,"id":"x","time":1798063146}""")
        container.store.removeServer("1")
        push.received(entry()!!.token, good)
        assertTrue(shown().isEmpty())
    }

    @Test fun appLockHidesTheText() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        container.store.setLockEnabled(true)
        deliver(message("a", "Geheimer Text"))
        assertFalse(shown().single().extras.toString().let { "Geheim" in it || "Tower" in it })
    }

    @Test fun bothWaysTogetherReportOnlyOnce() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        deliver(message("a"))
        val time = Instant.ofEpochSecond(1798063146)
        val same = ServerNotification("n1", "Temperature", "Disk 3 is hot", "49 C", Importance.ALERT, time.minusSeconds(1), archived = false)
        val other = same.copy(id = "n2", subject = "Disk 5 is hot")
        val later = same.copy(id = "n3", timestamp = time.plusSeconds(3600))
        assertEquals(listOf(other, later), push.unseen("1", listOf(same, other, later)))
        push.remember("1", listOf(other))
        deliver(message("z", "Disk 5 is hot"))
        assertEquals("kam schon mit der regelmäßigen Prüfung", 1, shown().size)
    }

    @Test fun messagesThatOnlyBeginAlikeAllArrive() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        val start = "The following container stopped unexpectedly: "
        deliver(message("a", start + "plex"))
        deliver(message("b", start + "vaultwarden", time = 1798063150))
        deliver(message("c", start + "plex", more = ""","more":"Exit code 1""""))
        assertEquals(3, shown().size)
        val time = Instant.ofEpochSecond(1798063146)
        fun polled(id: String, name: String, description: String = "49 C") = ServerNotification(id, "Temperature", start + name, description, Importance.ALERT, time, archived = false)
        val other = listOf(polled("n2", "nextcloud"), polled("n3", "plex", "50 C"))
        assertEquals(other, push.unseen("1", listOf(polled("n1", "plex")) + other))
        // Zweimal derselbe Text in der Abfrage sind zwei Meldungen.
        push.remember("1", other)
        assertEquals(other, push.unseen("1", other))
    }

    @Test fun shortenedAndFormattedTextsAreStillTheSame() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        val long = "Container update " + "x".repeat(400)
        deliver("""{"v":1,"id":"a","time":1798063146,"level":"alert","event":"Docker","subject":"A & B","text":"${long.take(299)}…"}""")
        val polled = ServerNotification("n", "Docker", "A &amp; B", "<b>Container</b><br>update " + "x".repeat(400), Importance.ALERT, Instant.ofEpochSecond(1798063146), archived = false)
        assertEquals(emptyList<Any>(), push.unseen("1", listOf(polled)))
    }

    @Test fun messagesDisappearWithTheConnection() = runBlocking {
        push.connect(connection, PushLevel.ALL)
        deliver(message("a"))
        push.moved(entry()!!.token, "https://fcm.googleapis.com/fcm/send/neu")
        assertEquals(2, shown().size)
        push.disconnect(connection)
        assertEquals(0, shown().size)
        push.connect(connection, PushLevel.ALL)
        container.store.setLockEnabled(true)
        deliver(message("b"))
        assertEquals(1, shown().size)
        push.watch()
        container.store.removeServer("1")
        // Hier nur den Speicher der App fragen: Ein zweiter Leser der Datei kann ihr das laufende Schreiben abbrechen.
        withTimeout(5_000) { while (push.data.value?.servers?.isEmpty() != true || shown().isNotEmpty()) delay(20) }
        assertNull(entry())
    }

    @Test fun aNewAddressReachesTheServerOrIsReported() = runBlocking {
        push.connect(connection, PushLevel.ALERTS)
        push.moved(entry()!!.token, "https://fcm.googleapis.com/fcm/send/neu")
        assertFalse(entry()!!.registered)
        assertEquals(listOf("Instant messages need a new connection"), shown().map { it.title() })
        push.finish(connection)
        assertTrue(entry()!!.registered)
        assertEquals(2, sent("register").size)
        assertEquals("alert", sent("register").last()["level"])
    }

    @Test fun googlesAnswersAreChecked() {
        val address = "dVx1:APA91bE_" + "x".repeat(120)
        assertEquals(address, GooglePush.registeredToken("0:token:$address"))
        listOf("", "0:token", "0:token:kurz", "0:token:https://evil.example/" + "x".repeat(40)).forEach { assertNull(it, GooglePush.registeredToken(it)) }
        assertEquals("token" to "https://fcm.googleapis.com/fcm/send/$address", GooglePush.movedTo("0:token:$address"))
    }
}

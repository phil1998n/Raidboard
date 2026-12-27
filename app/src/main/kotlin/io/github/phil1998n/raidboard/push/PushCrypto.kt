// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.push

import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.AlgorithmParameters
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.interfaces.ECPublicKey
import java.security.spec.ECFieldFp
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.security.spec.PKCS8EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Schlüssel dieses Handys für einen Server. [publicKey] und [auth] bekommt der Server, [privateKey] (PKCS 8) verlässt die App nie. */
class PushKeys(val publicKey: ByteArray, val privateKey: ByteArray, val auth: ByteArray) {
    companion object {
        fun create(): PushKeys {
            val pair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec(CURVE)) }.generateKeyPair()
            return PushKeys((pair.public as ECPublicKey).w.toBytes(), pair.private.encoded, ByteArray(16).also(SecureRandom()::nextBytes))
        }
    }
}

private const val CURVE = "secp256r1"
private const val POINT_SIZE = 65
private const val HEADER_SIZE = 16 + 4 + 1 + POINT_SIZE
private const val TAG_SIZE = 16
/** Mehr nimmt kein Zustelldienst an. */
private const val MAX_MESSAGE = 4096

/**
 * Entschlüsselt eine Web-Push-Nachricht nach RFC 8291 und RFC 8188 (aes128gcm). `null` bei allem, was nicht mit den
 * Schlüsseln dieses Handys verschlüsselt wurde. Web-Push-Nachrichten bestehen immer aus einem einzigen Abschnitt.
 */
internal fun decryptPush(message: ByteArray, keys: PushKeys): ByteArray? {
    if (message.size !in HEADER_SIZE + TAG_SIZE + 1..MAX_MESSAGE || message[20].toInt() != POINT_SIZE) return null
    val salt = message.copyOfRange(0, 16)
    val recordSize = ByteBuffer.wrap(message, 16, 4).int.toLong() and 0xFFFFFFFF
    val senderKey = message.copyOfRange(21, HEADER_SIZE)
    if (recordSize < message.size - HEADER_SIZE) return null
    return try {
        val secret = agree(keys.privateKey, senderKey) ?: return null
        val material = hkdf(keys.auth, secret, "WebPush: info\u0000".toByteArray() + keys.publicKey + senderKey, 32)
        val key = hkdf(salt, material, "Content-Encoding: aes128gcm\u0000".toByteArray(), 16)
        val nonce = hkdf(salt, material, "Content-Encoding: nonce\u0000".toByteArray(), 12)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_SIZE * 8, nonce)) }
        val plain = cipher.doFinal(message, HEADER_SIZE, message.size - HEADER_SIZE)
        // Hinter dem Inhalt steht im letzten Abschnitt eine 2, danach nur noch Nullen zum Auffüllen.
        val end = plain.indexOfLast { it.toInt() != 0 }
        if (end < 0 || plain[end].toInt() != 2) null else plain.copyOf(end)
    } catch (_: GeneralSecurityException) {
        null
    }
}

private fun agree(privateKey: ByteArray, senderKey: ByteArray): ByteArray? {
    val parameters = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec(CURVE)) }.getParameterSpec(ECParameterSpec::class.java)
    val point = pointOf(senderKey, parameters) ?: return null
    val factory = KeyFactory.getInstance("EC")
    return KeyAgreement.getInstance("ECDH").run {
        init(factory.generatePrivate(PKCS8EncodedKeySpec(privateKey)))
        doPhase(factory.generatePublic(ECPublicKeySpec(point, parameters)), true)
        generateSecret()
    }
}

/** Ein Punkt neben der Kurve könnte etwas über den privaten Schlüssel verraten. Nicht jede Android-Fassung prüft das selbst. */
private fun pointOf(raw: ByteArray, parameters: ECParameterSpec): ECPoint? {
    if (raw.size != POINT_SIZE || raw[0].toInt() != 4) return null
    val x = BigInteger(1, raw.copyOfRange(1, 33))
    val y = BigInteger(1, raw.copyOfRange(33, POINT_SIZE))
    val curve = parameters.curve
    val p = (curve.field as ECFieldFp).p
    val onCurve = x < p && y < p && y.pow(2).subtract(x.pow(3).add(curve.a.multiply(x)).add(curve.b)).mod(p).signum() == 0
    return if (onCurve) ECPoint(x, y) else null
}

private fun ECPoint.toBytes(): ByteArray {
    fun BigInteger.fixed() = toByteArray().let { bytes -> ByteArray(32).also { bytes.copyInto(it, maxOf(0, 32 - bytes.size), maxOf(0, bytes.size - 32)) } }
    return byteArrayOf(4) + affineX.fixed() + affineY.fixed()
}

/** RFC 5869 für höchstens 32 Bytes. */
private fun hkdf(salt: ByteArray, material: ByteArray, info: ByteArray, length: Int): ByteArray {
    fun hmac(key: ByteArray, data: ByteArray) = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(key, "HmacSHA256")) }.doFinal(data)
    return hmac(hmac(salt, material), info + 1).copyOf(length)
}

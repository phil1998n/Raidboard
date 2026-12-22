// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.jcraft.jsch.Identity
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.math.BigInteger
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64

/** Ein eigener SSH-Schlüssel je Server. */
interface SshKeys {
    fun getOrCreate(serverId: String): KeyPair
    fun delete(serverId: String)
}

/** Der private Schlüssel entsteht im Android Keystore und kann ihn nie verlassen, auch nicht durch die App selbst. */
class KeystoreSshKeys : SshKeys {
    private val store get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    @Synchronized
    override fun getOrCreate(serverId: String): KeyPair {
        val store = store
        val private = store.getKey(alias(serverId), null) as? PrivateKey
        val public = store.getCertificate(alias(serverId))?.publicKey
        if (private != null && public != null) return KeyPair(public, private)
        return KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
            initialize(
                KeyGenParameterSpec.Builder(alias(serverId), KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .build(),
            )
        }.generateKeyPair()
    }

    override fun delete(serverId: String) = store.deleteEntry(alias(serverId))

    private fun alias(serverId: String) = "raidboard.ssh.$serverId"
}

/** Zeile für `authorized_keys`. */
internal fun KeyPair.authorizedKey() = "$ALGORITHM ${Base64.getEncoder().encodeToString((public as ECPublicKey).sshBlob())} raidboard"

/** Lässt JSch mit einem Schlüssel unterschreiben, dessen Inhalt die App nicht kennt. */
internal class KeyIdentity(private val keys: KeyPair) : Identity {
    override fun setPassphrase(passphrase: ByteArray?) = true
    override fun getPublicKeyBlob() = (keys.public as ECPublicKey).sshBlob()
    override fun getAlgName() = ALGORITHM
    override fun getName() = "raidboard"
    override fun isEncrypted() = false
    override fun clear() = Unit

    override fun getSignature(data: ByteArray): ByteArray {
        val der = Signature.getInstance("SHA256withECDSA").run {
            initSign(keys.private)
            update(data)
            sign()
        }
        val (r, s) = derIntegers(der)
        return sshBytes { string(ALGORITHM.toByteArray()); string(sshBytes { string(r.toByteArray()); string(s.toByteArray()) }) }
    }

    /** DER: SEQUENCE { INTEGER r, INTEGER s }. Bei P-256 passen alle Längen in ein Byte. */
    private fun derIntegers(der: ByteArray): Pair<BigInteger, BigInteger> {
        val rLength = der[3].toInt()
        val sStart = 4 + rLength + 2
        return BigInteger(der.copyOfRange(4, 4 + rLength)) to BigInteger(der.copyOfRange(sStart, sStart + der[sStart - 1]))
    }
}

private const val ALGORITHM = "ecdsa-sha2-nistp256"

private fun ECPublicKey.sshBlob() = sshBytes {
    string(ALGORITHM.toByteArray())
    string("nistp256".toByteArray())
    string(byteArrayOf(4) + w.affineX.fixed() + w.affineY.fixed())
}

private fun BigInteger.fixed(): ByteArray = toByteArray().let { bytes ->
    ByteArray((32 - bytes.size).coerceAtLeast(0)) + bytes.takeLast(32)
}

private fun sshBytes(write: DataOutputStream.() -> Unit) = ByteArrayOutputStream().also { DataOutputStream(it).write() }.toByteArray()

private fun DataOutputStream.string(bytes: ByteArray) {
    writeInt(bytes.size)
    write(bytes)
}

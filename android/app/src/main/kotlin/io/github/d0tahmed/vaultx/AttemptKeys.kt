package io.github.d0tahmed.vaultx

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.security.keystore.KeyProtection
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.SecretKeySpec

/**
 * Single-use HMAC keys in the Android keystore.
 *
 * Every PIN attempt needs one answer from one of these keys, and the key is
 * destroyed as it answers. From Android 12 the destruction is not done by this
 * class: `setMaxUsageCount(1)` hands it to the keystore, and on phones with
 * [PackageManager.FEATURE_KEYSTORE_SINGLE_USE_KEY] to the security chip. An
 * attacker who rewrites this file still gets one answer per key.
 */
internal class AttemptKeys(private val context: Context) {

    class Spent : Exception()

    private val store: KeyStore = KeyStore.getInstance(STORE).apply { load(null) }

    val strength: String by lazy {
        when {
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S -> "app"
            context.packageManager.hasSystemFeature(
                PackageManager.FEATURE_KEYSTORE_SINGLE_USE_KEY
            ) && probeIsInHardware() -> "hardware"
            else -> "system"
        }
    }

    fun provision(alias: String, key: ByteArray) {
        val protection = KeyProtection.Builder(KeyProperties.PURPOSE_SIGN)
            .setDigests(KeyProperties.DIGEST_SHA256)
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setMaxUsageCount(1)
            }
            .build()
        try {
            store.setEntry(
                alias,
                KeyStore.SecretKeyEntry(SecretKeySpec(key, ALGORITHM)),
                protection
            )
        } finally {
            key.fill(0)
        }
    }

    fun spend(alias: String, message: ByteArray, rounds: Int): ByteArray {
        val mac = Mac.getInstance(ALGORITHM)
        try {
            mac.init(keyAt(alias) ?: throw Spent())
            var block = message
            try {
                repeat(rounds) { block = mac.doFinal(block) }
            } finally {
                destroy(alias)
            }
            return block
        } catch (e: Spent) {
            throw e
        } catch (e: Exception) {
            // The keystore reports a used-up key as an invalid one.
            if (!store.containsAlias(alias)) throw Spent()
            throw e
        }
    }

    fun destroy(alias: String) = store.deleteEntry(alias)

    fun aliases(): List<String> =
        store.aliases().toList().filter { it.startsWith(PREFIX) && !it.endsWith(PROBE) }

    private fun keyAt(alias: String): SecretKey? = store.getKey(alias, null) as? SecretKey

    /** Checks where such a key really ends up instead of trusting a flag. */
    private fun probeIsInHardware(): Boolean = try {
        provision(PREFIX + PROBE, ByteArray(32).also { SecureRandom().nextBytes(it) })
        val key = keyAt(PREFIX + PROBE)!!
        val info = SecretKeyFactory.getInstance(key.algorithm, STORE)
            .getKeySpec(key, KeyInfo::class.java) as KeyInfo
        info.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
            info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
    } catch (_: Exception) {
        false
    } finally {
        runCatching { destroy(PREFIX + PROBE) }
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val ALGORITHM = KeyProperties.KEY_ALGORITHM_HMAC_SHA256
        const val PREFIX = "vaultx."
        const val PROBE = "probe"
    }
}

package io.github.d0tahmed.vaultx

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * A device key that only a live fingerprint or face can release.
 *
 * The match is not a yes or no that app code acts on. The keystore key is
 * created with `setUserAuthenticationRequired(true)` and used through the
 * prompt's `CryptoObject`, so the security chip does the decryption itself and
 * only after a match. Skipping the prompt leaves an attacker with ciphertext.
 *
 * Only strong (class 3) biometrics count. Camera-only face unlock on many
 * phones is weaker than that, can be fooled by a photo, and is refused.
 */
internal class BiometricKey(private val activity: FragmentActivity) {

    class Failure(val code: String, message: String?) : Exception(message)

    val ready: Boolean
        get() = BiometricManager.from(activity).canAuthenticate(BIOMETRIC_STRONG) ==
            BiometricManager.BIOMETRIC_SUCCESS

    /** Creates a fresh device key and returns it with its encrypted copy. */
    fun enrol(done: (Result<Map<String, ByteArray>>) -> Unit) {
        if (!ready) return done(failure("unavailable"))
        val deviceKey = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val cipher = try {
            forget()
            Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, create()) }
        } catch (e: Exception) {
            return done(failure("unavailable", e.message))
        }
        prompt(cipher, "Turn on fingerprint unlock", "Cancel") { result ->
            done(result.mapCatching { unlocked ->
                mapOf(
                    "wrapped" to unlocked.doFinal(deviceKey),
                    "iv" to unlocked.iv,
                    "key" to deviceKey
                )
            })
        }
    }

    fun unlock(wrapped: ByteArray, iv: ByteArray, done: (Result<ByteArray>) -> Unit) {
        val cipher = try {
            val key = load() ?: return done(failure("changed"))
            Cipher.getInstance(TRANSFORMATION)
                .apply { init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, iv)) }
        } catch (e: KeyPermanentlyInvalidatedException) {
            forget()
            return done(failure("changed"))
        } catch (e: Exception) {
            return done(failure("unavailable", e.message))
        }
        prompt(cipher, "Unlock VaultX", "Use PIN") { result ->
            done(result.mapCatching { it.doFinal(wrapped) })
        }
    }

    fun forget() {
        store().deleteEntry(ALIAS)
    }

    private fun create(): SecretKey {
        val spec = KeyGenParameterSpec.Builder(
            ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            // Someone who adds their own fingerprint must not inherit access.
            .setInvalidatedByBiometricEnrollment(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // 0 seconds: every single use needs its own match.
            spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                generator.init(spec.setIsStrongBoxBacked(true).build())
                return generator.generateKey()
            } catch (_: Exception) {
                // No separate security chip; the TEE does it.
                spec.setIsStrongBoxBacked(false)
            }
        }
        generator.init(spec.build())
        return generator.generateKey()
    }

    private fun prompt(
        cipher: Cipher,
        title: String,
        negative: String,
        done: (Result<Cipher>) -> Unit
    ) {
        var settled = false
        fun settle(result: Result<Cipher>) {
            if (settled) return
            settled = true
            done(result)
        }
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                val unlocked = result.cryptoObject?.cipher
                settle(if (unlocked == null) failure("unavailable") else Result.success(unlocked))
            }

            override fun onAuthenticationError(code: Int, message: CharSequence) = settle(
                failure(
                    when (code) {
                        BiometricPrompt.ERROR_USER_CANCELED,
                        BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                        BiometricPrompt.ERROR_CANCELED -> "cancelled"
                        BiometricPrompt.ERROR_LOCKOUT,
                        BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> "lockout"
                        else -> "unavailable"
                    },
                    message.toString()
                )
            )
        }
        BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback).authenticate(
            BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setNegativeButtonText(negative)
                .setAllowedAuthenticators(BIOMETRIC_STRONG)
                .setConfirmationRequired(false)
                .build(),
            BiometricPrompt.CryptoObject(cipher)
        )
    }

    private fun store() = KeyStore.getInstance(STORE).apply { load(null) }

    private fun load(): SecretKey? = store().getKey(ALIAS, null) as? SecretKey

    private fun <T> failure(code: String, message: String? = null): Result<T> =
        Result.failure(Failure(code, message))

    private companion object {
        const val ALIAS = "biometric.device_key"
        const val STORE = "AndroidKeyStore"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val TAG_BITS = 128
    }
}

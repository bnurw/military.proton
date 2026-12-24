package com.military.proton

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * AES-256-GCM encryption for policy files, key held in Android Keystore
 * (never leaves the secure hardware/TEE where available).
 *
 * File format: one line "MPENC1:<base64 iv>:<base64 ciphertext>".
 * A file without the prefix is treated as legacy plaintext (Phase 1
 * installs) and migrated to encrypted form on the next save.
 *
 * Fail-closed contract: if decryption fails (key invalidated, file
 * tampered), callers get null and must NOT treat that as "no contract".
 * PolicyStore keeps the last successfully loaded policy in memory for
 * the running process so enforcement continues; a cold start with an
 * undecryptable signed policy records a tamper event and the Dart layer
 * re-syncs the contract from the server on next login/launch.
 */
object PolicyCrypto {
    private const val KEY_ALIAS = "military_proton_policy_key"
    private const val PREFIX = "MPENC1:"
    private const val GCM_TAG_BITS = 128
    private const val IV_BYTES = 12

    fun isEncrypted(content: String): Boolean = content.startsWith(PREFIX)

    fun encrypt(plaintext: String): String? = try {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        PREFIX + Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(ciphertext, Base64.NO_WRAP)
    } catch (_: Exception) {
        null
    }

    /** Returns plaintext, the input unchanged if legacy plaintext, or null on failure. */
    fun decrypt(content: String): String? {
        if (!isEncrypted(content)) return content // legacy plaintext, migrate on save
        return try {
            val parts = content.removePrefix(PREFIX).split(":", limit = 2)
            if (parts.size != 2) return null
            val iv = Base64.decode(parts[0], Base64.NO_WRAP)
            val ciphertext = Base64.decode(parts[1], Base64.NO_WRAP)
            if (iv.size != IV_BYTES) return null
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE, secretKey(),
                GCMParameterSpec(GCM_TAG_BITS, iv),
            )
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let {
            return it.secretKey
        }
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore",
        )
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }
}

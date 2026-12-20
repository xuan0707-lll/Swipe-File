package com.inspirationinbox.inspiration_next

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Only a fresh IV and authenticated ciphertext ever leave memory. */
internal class DeviceCredential(root: File) {
    private val path = File(root, "pairing.gcm")
    private val file = AtomicFile(path)
    private val store by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }
    private val alias = "inspiration.next.pairing.v1"

    // A temporarily locked Keystore must not prevent an offline capture.
    // Older AtomicFile implementations may briefly have just the backup.
    val present: Boolean get() = path.isFile || File("${path.path}.bak").isFile

    private fun key() = store.getKey(alias, null) as? SecretKey

    private fun generate(): SecretKey {
        val spec = KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }.generateKey()
    }

    fun save(text: String) {
        val bytes = text.toByteArray()
        require(bytes.size in 1..4096)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key() ?: generate())
        check(cipher.iv.size == 12)
        val encrypted = cipher.iv + cipher.doFinal(bytes)
        val out = file.startWrite()
        try {
            out.write(encrypted)
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
    }

    fun read(): String? {
        val secret = key() ?: return null
        if (!present) return null
        val encrypted = file.readFully()
        require(encrypted.size in 29..4124)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, encrypted, 0, 12))
        return String(cipher.doFinal(encrypted, 12, encrypted.size - 12), Charsets.UTF_8)
    }

    fun forget() {
        store.deleteEntry(alias)
        file.delete()
    }
}

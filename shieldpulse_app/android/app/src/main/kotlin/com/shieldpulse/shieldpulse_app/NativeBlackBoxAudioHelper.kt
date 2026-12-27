package com.shieldpulse.shieldpulse_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Native 15-second Zero-Knowledge Black-Box Audio recorder & AES-256-GCM uploader.
 *
 * Allows Quietpane to capture, encrypt, and upload 15-second ambient SOS audio
 * clues even when the app is closed or the phone screen is completely black.
 *
 * Security model:
 * - Circle symmetric keys synced from Flutter are immediately wrapped using an
 *   AndroidKeyStore hardware-backed AES-256-GCM key before touching disk.
 * - Unencrypted temp audio files are deleted from cache immediately after read.
 * - Ciphertext + 96-bit nonce + 128-bit GCM tag + AAD format is 100% compatible
 *   with Flutter's `AesGcmCryptoService.decryptBytes`.
 */
object NativeBlackBoxAudioHelper {
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val KEYSTORE_ALIAS = "quietpane_bg_audio_wrap_v1"
    private const val PREF_WRAPPED_KEYS = "wrapped_circle_keys_b64"
    private const val PREF_WRAPPED_IV = "wrapped_circle_keys_iv_b64"
    private const val GCM_TAG_BYTES = 16
    private const val GCM_NONCE_BYTES = 12

    private val isRecording = AtomicBoolean(false)

    private fun getOrCreateWrapKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = ks.getKey(KEYSTORE_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            ANDROID_KEYSTORE,
        )
        val spec = KeyGenParameterSpec.Builder(
            KEYSTORE_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    fun sealAndStoreCircleKeys(context: Context, keysJson: String) {
        val prefs = context.getSharedPreferences(MainActivity.COVERT_PREFS, Context.MODE_PRIVATE)
        val trimmed = keysJson.trim()
        if (trimmed.isEmpty() || trimmed == "[]") {
            prefs.edit()
                .remove(PREF_WRAPPED_KEYS)
                .remove(PREF_WRAPPED_IV)
                .apply()
            return
        }
        try {
            val wrapKey = getOrCreateWrapKey()
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, wrapKey)
            val encrypted = cipher.doFinal(trimmed.toByteArray(Charsets.UTF_8))
            val ivB64 = Base64.encodeToString(cipher.iv, Base64.NO_WRAP)
            val encB64 = Base64.encodeToString(encrypted, Base64.NO_WRAP)
            prefs.edit()
                .putString(PREF_WRAPPED_KEYS, encB64)
                .putString(PREF_WRAPPED_IV, ivB64)
                .apply()
        } catch (_: Exception) {
            // Never fall back to plaintext key storage.
        }
    }

    fun loadUnsealedCircleKeys(context: Context): JSONArray {
        val prefs = context.getSharedPreferences(MainActivity.COVERT_PREFS, Context.MODE_PRIVATE)
        val encB64 = prefs.getString(PREF_WRAPPED_KEYS, null) ?: return JSONArray()
        val ivB64 = prefs.getString(PREF_WRAPPED_IV, null) ?: return JSONArray()
        return try {
            val wrapKey = getOrCreateWrapKey()
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val iv = Base64.decode(ivB64, Base64.NO_WRAP)
            val encrypted = Base64.decode(encB64, Base64.NO_WRAP)
            cipher.init(Cipher.DECRYPT_MODE, wrapKey, GCMParameterSpec(128, iv))
            val clear = cipher.doFinal(encrypted)
            JSONArray(String(clear, Charsets.UTF_8))
        } catch (_: Exception) {
            JSONArray()
        }
    }

    fun recordAudioBytes(context: Context, durationSeconds: Int = 15): ByteArray? {
        val micGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!micGranted) return null
        if (!isRecording.compareAndSet(false, true)) return null

        val tempFile = File(context.cacheDir, "qp_clue_${System.currentTimeMillis()}.m4a")
        var recorder: MediaRecorder? = null
        return try {
            recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(context)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            recorder.setAudioSamplingRate(16000)
            recorder.setAudioEncodingBitRate(24000)
            recorder.setAudioChannels(1)
            recorder.setOutputFile(tempFile.absolutePath)
            recorder.prepare()
            recorder.start()
            Thread.sleep(durationSeconds.coerceIn(3, 30) * 1000L)
            recorder.stop()
            recorder.release()
            recorder = null

            if (tempFile.exists()) tempFile.readBytes() else null
        } catch (_: Exception) {
            try {
                recorder?.reset()
                recorder?.release()
            } catch (_: Exception) {
            }
            null
        } finally {
            try {
                tempFile.delete()
            } catch (_: Exception) {
            }
            isRecording.set(false)
        }
    }

    fun recordEncryptAndUploadForEvent(
        context: Context,
        baseUrl: String,
        token: String,
        safetyEventId: String,
        durationSeconds: Int = 15,
    ) {
        val micGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!micGranted) return

        val keys = loadUnsealedCircleKeys(context)
        if (keys.length() == 0) return

        val audioBytes = recordAudioBytes(context, durationSeconds) ?: return
        if (audioBytes.isEmpty()) return

        val secureRandom = SecureRandom()
        val normalizedBase = baseUrl.trim().trimEnd('/')

        for (i in 0 until keys.length()) {
            try {
                val entry = keys.optJSONObject(i) ?: continue
                val circleId = entry.optString("circle_id").trim()
                val keyVersion = entry.optInt("key_version", 1)
                val keyB64 = entry.optString("key_b64").trim()
                if (circleId.isEmpty() || keyB64.isEmpty()) continue

                val keyBytes = Base64.decode(keyB64, Base64.DEFAULT)
                if (keyBytes.size != 32) continue

                val nonce = ByteArray(GCM_NONCE_BYTES).also { secureRandom.nextBytes(it) }
                val aad = "quietpane:audio-clue:v1:circle:$circleId:event:$safetyEventId"
                    .toByteArray(Charsets.UTF_8)

                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(
                    Cipher.ENCRYPT_MODE,
                    SecretKeySpec(keyBytes, "AES"),
                    GCMParameterSpec(128, nonce),
                )
                cipher.updateAAD(aad)
                val combined = cipher.doFinal(audioBytes)
                if (combined.size <= GCM_TAG_BYTES) continue

                val ciphertext = combined.copyOfRange(0, combined.size - GCM_TAG_BYTES)
                val mac = combined.copyOfRange(combined.size - GCM_TAG_BYTES, combined.size)

                val payload = JSONObject().apply {
                    put("circle_id", circleId)
                    put("key_version", keyVersion)
                    put("algorithm", "AES-256-GCM")
                    put("nonce_b64", Base64.encodeToString(nonce, Base64.NO_WRAP))
                    put("ciphertext_b64", Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                    put("mac_b64", Base64.encodeToString(mac, Base64.NO_WRAP))
                    put("mime_type", "audio/mp4")
                    put("duration_seconds", durationSeconds)
                    put("byte_size", audioBytes.size)
                }.toString()

                val url = URL("$normalizedBase/api/v1/safety/sos/$safetyEventId/audio-clues")
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 10_000
                    readTimeout = 15_000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $token")
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payload)
                }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {
                // Non-fatal per-circle upload; continue attempting remaining circles.
            }
        }
    }
}

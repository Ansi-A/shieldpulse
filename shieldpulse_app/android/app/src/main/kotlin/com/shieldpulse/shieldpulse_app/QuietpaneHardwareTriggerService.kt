package com.shieldpulse.shieldpulse_app

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Global Android AccessibilityService that listens ONLY to hardware volume key
 * combos (`Vol Down x3 + Vol Up x1` within 2.1s) in all states:
 *   - App open (screen ON) -> hands off to Flutter foreground UI
 *   - App closed/minimized (screen ON) -> fires native HTTP/SMS SOS + locks screen
 *   - Screen OFF / locked (black screen) -> uses local silent MediaSession +
 *     looping zero-amplitude AudioTrack + VOLUME_CHANGED_ACTION receiver
 *     (activated ONLY while screen is off) + short PARTIAL_WAKE_LOCK to detect
 *     hardware volume presses reliably on Samsung One UI and fire SOS silently.
 *
 * Never reads or inspects any screen content.
 */
class QuietpaneHardwareTriggerService : AccessibilityService() {
    companion object {
        private const val MAX_BG_TRIGGERS_PER_SESSION = 5 // 1 main + 4 follow-ups (5 max)
        private const val BG_SOS_WINDOW_MS = 10 * 60 * 1000L // 10-minute rolling burst window
        private val ioExecutor = Executors.newCachedThreadPool()
    }

    private var screenReceiver: BroadcastReceiver? = null
    private var volumeReceiver: BroadcastReceiver? = null
    private var mediaSession: MediaSession? = null
    private var silentAudioTrack: AudioTrack? = null
    private var savedMusicVolume: Int = -1
    private var programmaticTargetVol: Int = -1
    private var programmaticIgnoreUntilMs: Long = 0L
    private var screenOffListenerActive: Boolean = false

    override fun onServiceConnected() {
        super.onServiceConnected()
        registerScreenReceiver()
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        if (pm != null && !pm.isInteractive) {
            enableScreenOffVolumeListener()
        }
    }

    override fun onDestroy() {
        disableScreenOffVolumeListener()
        unregisterScreenReceiver()
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Intentionally unused — we never inspect window or screen text.
    }

    override fun onInterrupt() {
        // No-op.
    }

    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (CovertComboDetector.onKeyEvent(event)) {
            handleCovertTrigger()
            return true
        }
        return super.onKeyEvent(event)
    }

    private fun handleCovertTrigger() {
        pulseSilentHaptic()
        if (MainActivity.dispatchLiveCovertCombo()) {
            return
        }

        // App is backgrounded/closed or screen is off:
        // 1. Immediately fire Covert SOS directly from native Kotlin HTTP (or
        //    Dual-SIM offline SMS fallback) with a short PARTIAL_WAKE_LOCK so
        //    Samsung Doze cannot stall the socket. Never cold-start MainActivity
        //    here — doing so causes the black -> app flash -> black flicker.
        sendBackgroundCovertSos()

        // 2. If the screen is currently ON (and app is not open), immediately
        //    lock/turn off the real screen in 1 frame. If the screen is already
        //    OFF, stay completely dark and silent.
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val isInteractive = pm?.isInteractive ?: false
        if (isInteractive && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
            } catch (_: Exception) {
            }
        }
    }

    private fun registerScreenReceiver() {
        if (screenReceiver != null) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
        }
        screenReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                when (intent?.action) {
                    Intent.ACTION_SCREEN_OFF -> enableScreenOffVolumeListener()
                    Intent.ACTION_SCREEN_ON -> disableScreenOffVolumeListener()
                }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(screenReceiver, filter)
        }
    }

    private fun unregisterScreenReceiver() {
        val r = screenReceiver ?: return
        try {
            unregisterReceiver(r)
        } catch (_: IllegalArgumentException) {
        }
        screenReceiver = null
    }

    /**
     * Activates a Samsung One UI-compatible screen-OFF volume key listener.
     *
     * Using `setPlaybackToLocal` + a looping zero-amplitude `AudioTrack` keeps
     * hardware volume presses routed to `STREAM_MUSIC` while the screen is OFF,
     * where `VOLUME_CHANGED_ACTION` fires reliably even when Accessibility
     * `onKeyEvent` is skipped by PhoneWindowManager.
     *
     * Immediately torn down on `ACTION_SCREEN_ON` with original volume restored.
     */
    @Synchronized
    private fun enableScreenOffVolumeListener() {
        if (screenOffListenerActive) return
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val wasMusicPlaying = audioManager.isMusicActive

        try {
            val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val midVol = if (maxVol >= 4) (maxVol / 2).coerceIn(2, maxVol - 2) else -1

            if (!wasMusicPlaying) {
                savedMusicVolume = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                if (midVol >= 0 && savedMusicVolume != midVol) {
                    programmaticTargetVol = midVol
                    programmaticIgnoreUntilMs = SystemClock.elapsedRealtime() + 400L
                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, midVol, 0)
                }

                startSilentLoopingTrack()

                val session = MediaSession(this, "QuietpaneCovertTrigger")
                @Suppress("DEPRECATION")
                session.setFlags(
                    MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                        MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS
                )
                session.setCallback(object : MediaSession.Callback() {})
                val playbackState = PlaybackState.Builder()
                    .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE)
                    .setState(PlaybackState.STATE_PLAYING, 0L, 1.0f)
                    .build()
                session.setPlaybackState(playbackState)
                session.setPlaybackToLocal(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                session.isActive = true
                mediaSession = session
            }

            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (intent?.action != "android.media.VOLUME_CHANGED_ACTION") return
                    val streamType = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", -1)
                    if (streamType != AudioManager.STREAM_MUSIC) return

                    val newVol = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_VALUE", -1)
                    val prevVol = intent.getIntExtra("android.media.EXTRA_PREV_VOLUME_STREAM_VALUE", -1)
                    if (newVol < 0 || prevVol < 0 || newVol == prevVol) return

                    val now = SystemClock.elapsedRealtime()
                    if (newVol == programmaticTargetVol && now <= programmaticIgnoreUntilMs) {
                        programmaticTargetVol = -1
                        return
                    }

                    val keyCode = if (newVol < prevVol) {
                        KeyEvent.KEYCODE_VOLUME_DOWN
                    } else {
                        KeyEvent.KEYCODE_VOLUME_UP
                    }

                    if (!wasMusicPlaying && midVol >= 0 && (newVol <= 1 || newVol >= maxVol - 1)) {
                        try {
                            programmaticTargetVol = midVol
                            programmaticIgnoreUntilMs = now + 400L
                            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, midVol, 0)
                        } catch (_: Exception) {
                        }
                    }

                    if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) {
                        acquireShortComboWakeLock()
                    }
                    if (CovertComboDetector.onVolumeKeyCode(keyCode)) {
                        handleCovertTrigger()
                    }
                }
            }

            val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                registerReceiver(receiver, filter)
            }
            volumeReceiver = receiver
            screenOffListenerActive = true
        } catch (_: Exception) {
            disableScreenOffVolumeListener()
        }
    }

    @Synchronized
    private fun disableScreenOffVolumeListener() {
        val receiver = volumeReceiver
        volumeReceiver = null
        if (receiver != null) {
            try {
                unregisterReceiver(receiver)
            } catch (_: IllegalArgumentException) {
            }
        }
        stopSilentLoopingTrack()
        val session = mediaSession
        mediaSession = null
        if (session != null) {
            try {
                session.isActive = false
                session.release()
            } catch (_: Exception) {
            }
        }
        if (savedMusicVolume >= 0) {
            try {
                val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                audioManager?.setStreamVolume(AudioManager.STREAM_MUSIC, savedMusicVolume, 0)
            } catch (_: Exception) {
            }
            savedMusicVolume = -1
        }
        programmaticTargetVol = -1
        programmaticIgnoreUntilMs = 0L
        screenOffListenerActive = false
    }

    private fun acquireShortComboWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "quietpane:combo_window_lock")?.apply {
                acquire(2_500L)
            }
        } catch (_: Exception) {
        }
    }

    private fun startSilentLoopingTrack() {
        if (silentAudioTrack != null) return
        var track: AudioTrack? = null
        try {
            val sampleRate = 8000
            val numSamples = 800 // 100ms silent frame loop
            val silence = ShortArray(numSamples)
            val minBuf = AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            ).coerceAtLeast(numSamples * 2)

            track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(minBuf)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()

            track.write(silence, 0, silence.size)
            track.setLoopPoints(0, numSamples, -1)
            track.setVolume(0f)
            track.play()
            silentAudioTrack = track
        } catch (_: Exception) {
            try {
                track?.release()
            } catch (_: Exception) {
            }
            silentAudioTrack = null
        }
    }

    private fun stopSilentLoopingTrack() {
        val track = silentAudioTrack ?: return
        silentAudioTrack = null
        try {
            track.pause()
            track.flush()
            track.stop()
        } catch (_: Exception) {
        }
        try {
            track.release()
        } catch (_: Exception) {
        }
    }

    private fun sendBackgroundCovertSos() {
        val prefs = getSharedPreferences(MainActivity.COVERT_PREFS, Context.MODE_PRIVATE)
        val token = prefs.getString("access_token", null)?.trim()
        val baseUrl = prefs.getString("api_base_url", null)?.trim()?.trimEnd('/')
        val smsEnabled = prefs.getBoolean("offline_sms_enabled", false)
        val sosAudioEnabled = prefs.getBoolean("sos_audio_enabled", true)
        val smsNumbers = readOfflineSmsNumbers(prefs)
        val simSlot = prefs.getInt("offline_sms_sim_slot", 1) // Default SIM 2
        val userName = prefs.getString("user_full_name", null)?.trim()?.takeIf { it.isNotEmpty() }
            ?: "User"

        if ((token.isNullOrEmpty() || baseUrl.isNullOrEmpty()) &&
            (!smsEnabled || smsNumbers.isEmpty())
        ) {
            return
        }

        val now = System.currentTimeMillis()
        val windowStart = prefs.getLong("bg_sos_window_start_ms", 0L)
        var sentCount = prefs.getInt("bg_sos_count", 0)
        if (windowStart <= 0L || now - windowStart > BG_SOS_WINDOW_MS) {
            sentCount = 0
            prefs.edit().putLong("bg_sos_window_start_ms", now).putInt("bg_sos_count", 0).apply()
        }
        if (sentCount >= MAX_BG_TRIGGERS_PER_SESSION) {
            return
        }
        val nextCount = sentCount + 1

        val note = if (nextCount == 1) {
            "COVERT HARDWARE SOS (Screen-Off/Background) — Victim triggered discreet volume combo. Do NOT call directly."
        } else {
            "COVERT HARDWARE SOS (Follow-up #${nextCount - 1}/4, Background) — Victim re-triggered alarm; still in danger."
        }

        val clientEventId = "bg-sos-${UUID.randomUUID().toString().take(24)}"
        val clientCreatedAtIso = java.text.SimpleDateFormat(
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
            java.util.Locale.US,
        ).apply {
            timeZone = java.util.TimeZone.getTimeZone("UTC")
        }.format(java.util.Date(now))

        val payloadJson = JSONObject().apply {
            put("note", note)
            put("include_emergency_note", true)
            put("client_event_id", clientEventId)
            put("client_created_at", clientCreatedAtIso)
        }

        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wakeLock = try {
            pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "quietpane:covert_sos_lock")?.apply {
                acquire(40_000L)
            }
        } catch (_: Exception) {
            null
        }

        ioExecutor.execute {
            var serverAccepted = false
            var createdEventId = ""
            var sentSmsCount = 0
            var queuedOutbox = false
            try {
                if (!token.isNullOrEmpty() && !baseUrl.isNullOrEmpty() && hasActiveNetwork()) {
                    val url = URL("$baseUrl/api/v1/safety/sos")
                    val conn = (url.openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        connectTimeout = 4500
                        readTimeout = 5000
                        doOutput = true
                        setRequestProperty("Content-Type", "application/json")
                        setRequestProperty("Authorization", "Bearer $token")
                    }
                    OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                        writer.write(payloadJson.toString())
                    }
                    val code = conn.responseCode
                    serverAccepted = code in 200..299
                    if (serverAccepted) {
                        val responseText = try {
                            BufferedReader(InputStreamReader(conn.inputStream, Charsets.UTF_8))
                                .use { it.readText() }
                        } catch (_: Exception) {
                            ""
                        }
                        if (responseText.isNotEmpty()) {
                            createdEventId = JSONObject(responseText).optString("id").trim()
                        }
                    }
                    conn.disconnect()
                }
            } catch (_: Exception) {
                // Server unreachable — persist to durable outbox & fall through to SMS.
            } finally {
                try {
                    if (serverAccepted) {
                        prefs.edit().putInt("bg_sos_count", nextCount).apply()
                        // Stage 2: distinct double-pulse confirms SOS was accepted by server.
                        pulseSentConfirmationHaptic()
                        if (sosAudioEnabled &&
                            createdEventId.isNotEmpty() &&
                            !token.isNullOrEmpty() &&
                            !baseUrl.isNullOrEmpty()
                        ) {
                            NativeBlackBoxAudioHelper.recordEncryptAndUploadForEvent(
                                context = this,
                                baseUrl = baseUrl,
                                token = token,
                                safetyEventId = createdEventId,
                                durationSeconds = 15,
                            )
                        }
                    } else {
                        // QP-ADV-005: Persist offline background SOS in durable outbox
                        // so it is automatically flushed when connectivity returns.
                        if (!token.isNullOrEmpty() && !baseUrl.isNullOrEmpty()) {
                            queuedOutbox = enqueueOfflineBackgroundSos(prefs, payloadJson)
                        }
                        if (smsEnabled && smsNumbers.isNotEmpty() && nextCount <= MAX_BG_TRIGGERS_PER_SESSION) {
                            val gpsLink = OfflineSmsHelper.readLastKnownGpsLink(this)
                            val smsBody =
                                "SHIELDPULSE SOS from $userName! Emergency alert triggered (offline). Please check on me immediately.$gpsLink"
                            sentSmsCount =
                                OfflineSmsHelper.sendSmsToMany(this, smsNumbers, smsBody, simSlot)
                            if (sentSmsCount > 0) {
                                pulseSentConfirmationHaptic()
                            }
                        }
                        if (queuedOutbox || sentSmsCount > 0) {
                            prefs.edit().putInt("bg_sos_count", nextCount).apply()
                        }
                    }
                } catch (_: Exception) {
                }
                try {
                    if (wakeLock?.isHeld == true) wakeLock.release()
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun enqueueOfflineBackgroundSos(
        prefs: android.content.SharedPreferences,
        payload: JSONObject,
    ): Boolean {
        return try {
            val raw = prefs.getString("pending_bg_sos_outbox_json", null)
            val arr = if (!raw.isNullOrBlank()) JSONArray(raw) else JSONArray()
            if (arr.length() >= MAX_BG_TRIGGERS_PER_SESSION) {
                return false
            }
            arr.put(payload)
            prefs.edit().putString("pending_bg_sos_outbox_json", arr.toString()).apply()
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun hasActiveNetwork(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return true
            val network = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(network) ?: return false
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        } catch (_: Exception) {
            true
        }
    }

    private fun readOfflineSmsNumbers(prefs: android.content.SharedPreferences): List<String> {
        val rawJson = prefs.getString("offline_sms_numbers_json", null)
        if (!rawJson.isNullOrEmpty()) {
            try {
                val arr = JSONArray(rawJson)
                val out = mutableListOf<String>()
                for (i in 0 until arr.length()) {
                    val v = arr.optString(i).trim()
                    if (v.isNotEmpty()) out.add(v)
                }
                if (out.isNotEmpty()) return out.distinct()
            } catch (_: Exception) {
            }
        }
        val legacy = prefs.getString("offline_sms_number", null)?.trim().orEmpty()
        return if (legacy.isNotEmpty()) listOf(legacy) else emptyList()
    }

    /** Stage 1: Crisp 100ms single buzz acknowledging the volume combo was detected. */
    private fun pulseSilentHaptic() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrateEffect(VibrationEffect.createOneShot(100, VibrationEffect.DEFAULT_AMPLITUDE))
        } else {
            vibrateLegacy(100)
        }
    }

    /** Stage 2: Distinct double-buzz confirming SOS was accepted by server or sent via SMS. */
    private fun pulseSentConfirmationHaptic() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrateEffect(VibrationEffect.createWaveform(longArrayOf(0, 120, 80, 200), -1))
        } else {
            vibrateLegacy(260)
        }
    }

    private fun vibrateEffect(effect: VibrationEffect) {
        try {
            val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
            if (vibrator == null) return

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val attrs = VibrationAttributes.Builder()
                    .setUsage(VibrationAttributes.USAGE_ALARM)
                    .build()
                vibrator.vibrate(effect, attrs)
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val audioAttrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .build()
                @Suppress("DEPRECATION")
                vibrator.vibrate(effect, audioAttrs)
            }
        } catch (_: Exception) {
        }
    }

    private fun vibrateLegacy(durationMs: Long) {
        try {
            @Suppress("DEPRECATION")
            val v = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            @Suppress("DEPRECATION")
            v?.vibrate(durationMs)
        } catch (_: Exception) {
        }
    }
}

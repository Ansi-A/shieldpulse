package com.shieldpulse.shieldpulse_app

import android.Manifest
import android.app.ActivityManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener
import android.media.MediaPlayer
import android.os.BatteryManager
import org.json.JSONArray
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.view.KeyEvent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "quietpane/hardware"
        private const val EVENT_CHANNEL = "quietpane/hardware_events"
        private const val REQ_CODE_AUDIO = 9101
        private const val REQ_CODE_SMS = 9102
        private const val REQ_CODE_CAMERA = 9103
        const val EXTRA_COVERT_TRIGGER = "quietpane_covert_trigger"
        const val COVERT_PREFS = "quietpane_covert_prefs"

        @Volatile
        private var activeInstance: WeakReference<MainActivity>? = null

        fun dispatchLiveCovertCombo(): Boolean {
            val activity = activeInstance?.get() ?: return false
            if (activity.isFinishing || activity.isDestroyed) return false
            if (!activity.isForegroundResumed || activity.eventSink == null) return false
            Handler(Looper.getMainLooper()).post {
                activity.emitCovertCombo("vol_down_3_vol_up_1")
            }
            return true
        }

        fun dispatchSmsLocationReply(
            senderPhone: String,
            latitude: Double,
            longitude: Double,
            batteryPercent: Int?,
            receivedAtMs: Long,
        ) {
            val activity = activeInstance?.get() ?: return
            if (activity.isFinishing || activity.isDestroyed) return
            val sink = activity.eventSink ?: return
            Handler(Looper.getMainLooper()).post {
                sink.success(
                    mapOf(
                        "type" to "sms_location_reply",
                        "senderPhone" to senderPhone,
                        "latitude" to latitude,
                        "longitude" to longitude,
                        "batteryPercent" to batteryPercent,
                        "receivedAtMs" to receivedAtMs,
                    )
                )
            }
        }
    }

    internal var eventSink: EventChannel.EventSink? = null
    @Volatile
    internal var isForegroundResumed: Boolean = false
    private var systemReceiver: BroadcastReceiver? = null
    private var pendingCovertTrigger = false
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPermissionReqCode: Int = -1
    private var activeMediaPlayer: MediaPlayer? = null
    private var activePlaybackFile: File? = null
    private val audioExecutor = Executors.newSingleThreadExecutor()
    private var impactSensorMonitor: ImpactSensorMonitor? = null
    private var impactBackgroundEnabled: Boolean = false
    private var impactTelemetryEnabled: Boolean = false
    private var significantMotionListener: TriggerEventListener? = null

    override fun onResume() {
        super.onResume()
        isForegroundResumed = true
    }

    override fun onPause() {
        isForegroundResumed = false
        super.onPause()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Screen privacy (FLAG_SECURE) is user-configurable from Advanced Settings
        // (off by default so normal screenshots work unless the user enables it).
        // QP-ADV-027: Scrub any leftover temporary plaintext audio files on startup.
        try {
            cacheDir?.listFiles { f ->
                f.isFile && (f.name.startsWith("qp_clue_") || f.name.startsWith("qp_play_"))
            }?.forEach { it.delete() }
        } catch (_: Exception) {
        }
        activeInstance = WeakReference(this)
        if (intent?.getBooleanExtra(EXTRA_COVERT_TRIGGER, false) == true) {
            pendingCovertTrigger = true
            intent.removeExtra(EXTRA_COVERT_TRIGGER)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra(EXTRA_COVERT_TRIGGER, false)) {
            intent.removeExtra(EXTRA_COVERT_TRIGGER)
            if (eventSink != null) {
                emitCovertCombo("vol_down_3_vol_up_1", alreadySentInNative = true)
            } else {
                pendingCovertTrigger = true
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getBatteryInfo" -> result.success(readBatteryInfo())
                    "setExcludeFromRecents" -> {
                        val exclude = call.argument<Boolean>("exclude") ?: false
                        setExcludeRecents(exclude)
                        result.success(true)
                    }
                    "setScreenPrivacyEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(
                                    android.view.WindowManager.LayoutParams.FLAG_SECURE,
                                )
                            } else {
                                window.clearFlags(
                                    android.view.WindowManager.LayoutParams.FLAG_SECURE,
                                )
                            }
                        }
                        result.success(true)
                    }
                    "isAccessibilityTriggerEnabled" -> {
                        result.success(isAccessibilityServiceEnabled())
                    }
                    "openAccessibilitySettings" -> {
                        val settingsIntent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(settingsIntent)
                        result.success(true)
                    }
                    "openAppInfoSettings" -> {
                        val appInfoIntent = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            android.net.Uri.fromParts("package", packageName, null),
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(appInfoIntent)
                        result.success(true)
                    }
                    "openNotificationSettings" -> {
                        val notifIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        } else {
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.fromParts("package", packageName, null),
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        }
                        startActivity(notifIntent)
                        result.success(true)
                    }
                    "openLocationSettings" -> {
                        val locIntent = Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(locIntent)
                        result.success(true)
                    }
                    "syncCovertSession" -> {
                        val token = call.argument<String>("accessToken")
                        val baseUrl = call.argument<String>("apiBaseUrl")
                        val resetCount = call.argument<Boolean>("resetCount") ?: false
                        val sosAudioEnabled = call.argument<Boolean>("sosAudioEnabled") ?: true
                        val editor = getSharedPreferences(COVERT_PREFS, Context.MODE_PRIVATE).edit()
                        editor.putBoolean("sos_audio_enabled", sosAudioEnabled)
                        if (token.isNullOrEmpty() || baseUrl.isNullOrEmpty()) {
                            editor.remove("access_token").remove("api_base_url").putInt("bg_sos_count", 0)
                        } else {
                            editor.putString("access_token", token).putString("api_base_url", baseUrl)
                            if (resetCount) editor.putInt("bg_sos_count", 0)
                        }
                        editor.apply()
                        result.success(true)
                    }
                    "checkRuntimePermissions" -> {
                        result.success(
                            mapOf(
                                "microphone" to hasPermission(Manifest.permission.RECORD_AUDIO),
                                "sms" to (
                                    hasPermission(Manifest.permission.SEND_SMS) &&
                                    hasPermission(Manifest.permission.RECEIVE_SMS)
                                ),
                                "accessibility" to isAccessibilityServiceEnabled(),
                                "camera" to hasPermission(Manifest.permission.CAMERA),
                            )
                        )
                    }
                    "requestMicrophonePermission" -> {
                        requestSinglePermission(Manifest.permission.RECORD_AUDIO, REQ_CODE_AUDIO, result)
                    }
                    "requestCameraPermission" -> {
                        requestSinglePermission(Manifest.permission.CAMERA, REQ_CODE_CAMERA, result)
                    }
                    "requestSmsPermission" -> {
                        val missing = mutableListOf<String>()
                        if (!hasPermission(Manifest.permission.SEND_SMS)) {
                            missing.add(Manifest.permission.SEND_SMS)
                        }
                        if (!hasPermission(Manifest.permission.RECEIVE_SMS)) {
                            missing.add(Manifest.permission.RECEIVE_SMS)
                        }
                        if (!hasPermission(Manifest.permission.READ_PHONE_STATE)) {
                            missing.add(Manifest.permission.READ_PHONE_STATE)
                        }
                        if (missing.isEmpty()) {
                            result.success(true)
                        } else {
                            pendingPermissionResult?.success(false)
                            pendingPermissionResult = result
                            pendingPermissionReqCode = REQ_CODE_SMS
                            ActivityCompat.requestPermissions(
                                this,
                                missing.toTypedArray(),
                                REQ_CODE_SMS,
                            )
                        }
                    }
                    "syncOfflineSmsPingConfig" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        getSharedPreferences(COVERT_PREFS, Context.MODE_PRIVATE).edit()
                            .putBoolean("offline_sms_ping_enabled", enabled)
                            .apply()
                        result.success(true)
                    }
                    "setImpactDetectionEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        impactBackgroundEnabled = enabled
                        val ok = syncImpactSensorMonitor()
                        result.success(ok)
                    }
                    "setImpactTelemetryEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        impactTelemetryEnabled = enabled
                        val ok = syncImpactSensorMonitor()
                        result.success(ok)
                    }
                    "armSignificantMotionWake" -> {
                        result.success(armSignificantMotionTrigger())
                    }
                    "cancelSignificantMotionWake" -> {
                        cancelSignificantMotionTrigger()
                        result.success(true)
                    }
                    "vibrateImpactPulse" -> {
                        val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 350L)
                            .coerceIn(50L, 1200L)
                        triggerImpactVibration(durationMs)
                        result.success(true)
                    }
                    "sendOfflineLocationPing" -> {
                        val targetPhone = call.argument<String>("phoneNumber")?.trim().orEmpty()
                        val circleId = call.argument<String>("circleId")?.trim()
                        val simSlot = call.argument<Int>("simSlot") ?: 1
                        if (targetPhone.isEmpty()) {
                            result.success(mapOf("ok" to false, "error" to "Phone number is required."))
                        } else if (!hasPermission(Manifest.permission.SEND_SMS)) {
                            result.success(mapOf("ok" to false, "error" to "SMS permission is required."))
                        } else {
                            val pingSms = SmsLocationPingProtocol.buildPingRequestSms(this, circleId)
                            if (pingSms == null) {
                                result.success(
                                    mapOf(
                                        "ok" to false,
                                        "error" to "No synced circle encryption key found on this device.",
                                    )
                                )
                            } else {
                                val sent = OfflineSmsHelper.sendSms(this, targetPhone, pingSms, simSlot)
                                result.success(
                                    mapOf(
                                        "ok" to sent,
                                        "error" to if (sent) null else "SIM could not dispatch SMS. Check signal and SIM selection.",
                                    )
                                )
                            }
                        }
                    }
                    "consumeLatestSmsLocationReply" -> {
                        val prefs = getSharedPreferences(COVERT_PREFS, Context.MODE_PRIVATE)
                        val raw = prefs.getString("last_sms_loc_reply_json", null)
                        if (raw != null) {
                            prefs.edit().remove("last_sms_loc_reply_json").apply()
                        }
                        result.success(raw)
                    }
                    "consumePendingBackgroundSosOutbox" -> {
                        val prefs = getSharedPreferences(COVERT_PREFS, Context.MODE_PRIVATE)
                        val raw = prefs.getString("pending_bg_sos_outbox_json", null)
                        if (raw != null) {
                            prefs.edit().remove("pending_bg_sos_outbox_json").apply()
                        }
                        result.success(raw)
                    }
                    "clearNativeCovertState" -> {
                        // QP-ADV-018: Atomically wipe all native covert prefs (JWT,
                        // SMS numbers, ping toggle, cached GPS reply, wrapped keys) on logout.
                        val prefs = getSharedPreferences(COVERT_PREFS, Context.MODE_PRIVATE)
                        prefs.edit().clear().apply()
                        result.success(true)
                    }
                    "syncOfflineSmsConfig" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val rawNumbers = call.argument<List<String>>("phoneNumbers")
                        val singlePhone = call.argument<String>("phoneNumber")?.trim().orEmpty()
                        val numbers = (rawNumbers ?: if (singlePhone.isNotEmpty()) listOf(singlePhone) else emptyList())
                            .map { it.trim() }
                            .filter { it.isNotEmpty() }
                            .distinct()
                        val jsonArr = JSONArray().apply {
                            numbers.forEach { put(it) }
                        }
                        val simSlot = call.argument<Int>("simSlot") ?: 1
                        val userName = call.argument<String>("userFullName")?.trim() ?: ""
                        getSharedPreferences(COVERT_PREFS, Context.MODE_PRIVATE).edit()
                            .putBoolean("offline_sms_enabled", enabled)
                            .putString("offline_sms_numbers_json", jsonArr.toString())
                            .putString("offline_sms_number", numbers.firstOrNull() ?: "")
                            .putInt("offline_sms_sim_slot", simSlot)
                            .putString("user_full_name", userName)
                            .apply()
                        result.success(true)
                    }
                    "getAvailableSims" -> {
                        result.success(OfflineSmsHelper.getAvailableSims(this))
                    }
                    "syncAudioCircleKeys" -> {
                        val keysJson = call.argument<String>("keysJson") ?: "[]"
                        NativeBlackBoxAudioHelper.sealAndStoreCircleKeys(this, keysJson)
                        result.success(true)
                    }
                    "recordAudioClue" -> {
                        val durationSec = (call.argument<Int>("durationSeconds") ?: 15).coerceIn(3, 30)
                        recordEncryptedSourceAudioClue(durationSec, result)
                    }
                    "playAudioBytes" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null || bytes.isEmpty()) {
                            result.success(false)
                        } else {
                            playDecryptedAudioBytes(bytes, result)
                        }
                    }
                    "stopAudioPlayback" -> {
                        stopActivePlayback()
                        result.success(true)
                    }
                    "sendOfflineSms" -> {
                        val rawNumbers = call.argument<List<String>>("phoneNumbers")
                        val legacyPhone = call.argument<String>("phoneNumber")?.trim().orEmpty()
                        val targets = (rawNumbers ?: if (legacyPhone.isNotEmpty()) listOf(legacyPhone) else emptyList())
                            .map { it.trim() }
                            .filter { it.isNotEmpty() }
                            .distinct()
                        val msg = call.argument<String>("message")?.trim()
                        val simSlot = call.argument<Int>("simSlot") ?: -1
                        if (targets.isEmpty() || msg.isNullOrEmpty()) {
                            result.success(false)
                        } else {
                            val sentCount = OfflineSmsHelper.sendSmsToMany(this, targets, msg, simSlot)
                            result.success(sentCount > 0)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    registerSystemReceivers()
                    if (pendingCovertTrigger) {
                        pendingCovertTrigger = false
                        Handler(Looper.getMainLooper()).post {
                            emitCovertCombo("vol_down_3_vol_up_1", alreadySentInNative = true)
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    unregisterSystemReceivers()
                    eventSink = null
                }
            })
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (CovertComboDetector.onKeyEvent(event)) {
            emitCovertCombo("vol_down_3_vol_up_1")
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    private fun emitCovertCombo(comboName: String, alreadySentInNative: Boolean = false) {
        val batt = readBatteryInfo()
        eventSink?.success(
            mapOf(
                "type" to "covert_sos_combo",
                "combo" to comboName,
                "alreadySentInNative" to alreadySentInNative,
                "percent" to batt["percent"],
                "isCharging" to batt["isCharging"],
            )
        )
    }

    private fun isAccessibilityServiceEnabled(): Boolean {
        val expected = ComponentName(this, QuietpaneHardwareTriggerService::class.java)
            .flattenToString()
        val enabledServices = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        return enabledServices.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    private fun readBatteryInfo(): Map<String, Any?> {
        val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL

        val percent: Int? = if (level >= 0 && scale > 0) {
            ((level * 100.0) / scale).toInt().coerceIn(0, 100)
        } else {
            val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val prop = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
            if (prop in 0..100) prop else null
        }

        return mapOf(
            "percent" to percent,
            "isCharging" to isCharging,
        )
    }

    private fun setExcludeRecents(exclude: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            am?.appTasks?.firstOrNull()?.setExcludeFromRecents(exclude)
        }
    }

    private fun registerSystemReceivers() {
        if (systemReceiver != null) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SHUTDOWN)
        }
        systemReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Intent.ACTION_SHUTDOWN) {
                    val batt = readBatteryInfo()
                    eventSink?.success(
                        mapOf(
                            "type" to "shutdown",
                            "percent" to batt["percent"],
                            "isCharging" to batt["isCharging"],
                        )
                    )
                }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(systemReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(systemReceiver, filter)
        }
    }

    private fun unregisterSystemReceivers() {
        val r = systemReceiver ?: return
        try {
            unregisterReceiver(r)
        } catch (_: IllegalArgumentException) {
        }
        systemReceiver = null
    }

    private fun hasPermission(permission: String): Boolean {
        return ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestSinglePermission(
        permission: String,
        reqCode: Int,
        result: MethodChannel.Result,
    ) {
        if (hasPermission(permission)) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        pendingPermissionReqCode = reqCode
        ActivityCompat.requestPermissions(this, arrayOf(permission), reqCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == pendingPermissionReqCode && pendingPermissionResult != null) {
            val granted = if (requestCode == REQ_CODE_SMS) {
                hasPermission(Manifest.permission.SEND_SMS) &&
                    hasPermission(Manifest.permission.RECEIVE_SMS)
            } else {
                grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            }
            val cb = pendingPermissionResult
            pendingPermissionResult = null
            pendingPermissionReqCode = -1
            cb?.success(granted)
        }
    }

    private fun recordEncryptedSourceAudioClue(
        durationSeconds: Int,
        result: MethodChannel.Result,
    ) {
        if (!hasPermission(Manifest.permission.RECORD_AUDIO)) {
            result.success(null)
            return
        }
        val mainHandler = Handler(Looper.getMainLooper())
        audioExecutor.execute {
            val bytes = NativeBlackBoxAudioHelper.recordAudioBytes(this, durationSeconds)
            mainHandler.post { result.success(bytes) }
        }
    }

    private fun playDecryptedAudioBytes(
        bytes: ByteArray,
        result: MethodChannel.Result,
    ) {
        stopActivePlayback()
        try {
            val tempFile = File(cacheDir, "qp_play_${System.currentTimeMillis()}.m4a")
            tempFile.writeBytes(bytes)
            activePlaybackFile = tempFile
            val player = MediaPlayer().apply {
                setDataSource(tempFile.absolutePath)
                setOnCompletionListener { stopActivePlayback() }
                setOnErrorListener { _, _, _ ->
                    stopActivePlayback()
                    true
                }
                prepare()
                start()
            }
            activeMediaPlayer = player
            result.success(true)
        } catch (_: Exception) {
            stopActivePlayback()
            result.success(false)
        }
    }

    private fun stopActivePlayback() {
        try {
            activeMediaPlayer?.stop()
        } catch (_: Exception) {
        }
        try {
            activeMediaPlayer?.release()
        } catch (_: Exception) {
        }
        activeMediaPlayer = null
        try {
            activePlaybackFile?.delete()
        } catch (_: Exception) {
        }
        activePlaybackFile = null
    }

    private fun triggerImpactVibration(durationMs: Long) {
        try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            } ?: return
            if (!vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(
                    VibrationEffect.createOneShot(durationMs, VibrationEffect.DEFAULT_AMPLITUDE)
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(durationMs)
            }
        } catch (_: Exception) {
            // Ignore vibration failures on devices without haptic motors.
        }
    }

    private fun syncImpactSensorMonitor(): Boolean {
        val shouldRun = impactBackgroundEnabled || impactTelemetryEnabled
        if (!shouldRun) {
            impactSensorMonitor?.telemetryEnabled = false
            impactSensorMonitor?.stop()
            return true
        }
        val mainHandler = Handler(Looper.getMainLooper())
        val monitor = impactSensorMonitor ?: ImpactSensorMonitor(
            context = this,
            onCandidateWindow = { features ->
                mainHandler.post {
                    eventSink?.success(
                        mapOf(
                            "type" to "impact_candidate",
                            "features" to features,
                        )
                    )
                }
            },
            onLiveTelemetry = { aMagG, gyroRadS, tiltDeg ->
                mainHandler.post {
                    eventSink?.success(
                        mapOf(
                            "type" to "impact_telemetry",
                            "aMagG" to aMagG,
                            "gyroRadS" to gyroRadS,
                            "tiltDeg" to tiltDeg,
                        )
                    )
                }
            },
        ).also { impactSensorMonitor = it }
        monitor.telemetryEnabled = impactTelemetryEnabled
        return monitor.start()
    }

    private fun armSignificantMotionTrigger(): Boolean {
        val sm = getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return false
        val sigSensor = sm.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION) ?: return false
        cancelSignificantMotionTrigger()
        val listener = object : TriggerEventListener() {
            override fun onTrigger(event: TriggerEvent?) {
                significantMotionListener = null
                Handler(Looper.getMainLooper()).post {
                    eventSink?.success(mapOf("type" to "significant_motion_wake"))
                }
            }
        }
        val armed = sm.requestTriggerSensor(listener, sigSensor)
        if (armed) {
            significantMotionListener = listener
        }
        return armed
    }

    private fun cancelSignificantMotionTrigger() {
        val listener = significantMotionListener ?: return
        significantMotionListener = null
        val sm = getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
        val sigSensor = sm.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION) ?: return
        sm.cancelTriggerSensor(listener, sigSensor)
    }

    override fun onDestroy() {
        cancelSignificantMotionTrigger()
        impactSensorMonitor?.stop()
        impactSensorMonitor = null
        stopActivePlayback()
        unregisterSystemReceivers()
        if (activeInstance?.get() === this) {
            activeInstance = null
        }
        super.onDestroy()
    }
}

package com.shieldpulse.shieldpulse_app

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.BatteryManager
import android.os.Build
import android.os.CancellationSignal
import android.os.PowerManager
import android.provider.Telephony
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlin.math.abs

/**
 * Cryptographic protocol for zero-internet Guardian SMS Location Ping:
 *
 *   Request (Guardian -> Protected):
 *     `SP-LOC-REQ:<epoch_minute>:<hmac12_b64url>`
 *     where `hmac12` is the first 9 bytes (12 base64url chars) of
 *     HMAC-SHA256(circle_aes256_key, "SP-LOC-REQ:<epoch_minute>").
 *
 *   Reply (Protected -> Guardian):
 *     `SP-LOC-RES:<lat>,<lng>|Bat:<pct>%|https://maps.google.com/?q=<lat>,<lng>`
 *
 * Security properties:
 * - Strangers and spoofed numbers without the 256-bit Circle key are rejected.
 * - 10-minute timestamp window + 45-second rate limit prevents replay & spam.
 * - Opt-in consent toggle (`offline_sms_ping_enabled`, default OFF) + visible
 *   transparent notification on the responding phone whenever location is shared.
 */
object SmsLocationPingProtocol {
    const val REQ_PREFIX = "SP-LOC-REQ:"
    const val RES_PREFIX = "SP-LOC-RES:"
    private const val MAX_CLOCK_SKEW_MINUTES = 2L
    private const val MAC_BYTES = 16 // 128-bit truncated HMAC-SHA256 (22 base64url chars)

    private fun deriveSmsSubkey(circleKeyB64: String): ByteArray? {
        return try {
            val rawKey = Base64.decode(circleKeyB64.trim(), Base64.DEFAULT)
            if (rawKey.isEmpty()) return null
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(SecretKeySpec(rawKey, "HmacSHA256"))
            mac.doFinal("shieldpulse-sms-ping-v2".toByteArray(Charsets.UTF_8))
        } catch (_: Exception) {
            null
        }
    }

    fun computeMac128(circleKeyB64: String, message: String): String? {
        return try {
            val subkey = deriveSmsSubkey(circleKeyB64) ?: return null
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(SecretKeySpec(subkey, "HmacSHA256"))
            val digest = mac.doFinal(message.toByteArray(Charsets.UTF_8))
            Base64.encodeToString(
                digest.copyOf(MAC_BYTES),
                Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP,
            )
        } catch (_: Exception) {
            null
        }
    }

    data class VerifiedPingRequest(
        val circleKeyB64: String,
        val tsMin: Long,
        val nonce: String,
    )

    fun buildPingRequestSms(context: Context, circleId: String?): String? {
        val keys = NativeBlackBoxAudioHelper.loadUnsealedCircleKeys(context)
        if (keys.length() == 0) return null

        var chosenKeyB64: String? = null
        val targetCircle = circleId?.trim().orEmpty()
        for (i in 0 until keys.length()) {
            val entry = keys.optJSONObject(i) ?: continue
            val cid = entry.optString("circle_id").trim()
            val kb64 = entry.optString("key_b64").trim()
            if (kb64.isEmpty()) continue
            if (targetCircle.isNotEmpty() && cid == targetCircle) {
                chosenKeyB64 = kb64
                break
            }
            if (chosenKeyB64 == null) {
                chosenKeyB64 = kb64
            }
        }
        val keyB64 = chosenKeyB64 ?: return null
        val tsMin = System.currentTimeMillis() / 60_000L
        val nonceBytes = ByteArray(6)
        java.security.SecureRandom().nextBytes(nonceBytes)
        val nonce = Base64.encodeToString(
            nonceBytes,
            Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP,
        )
        val tag = computeMac128(keyB64, "REQ:$tsMin:$nonce") ?: return null
        return "$REQ_PREFIX$tsMin:$nonce:$tag"
    }

    fun verifyPingRequest(context: Context, rawBody: String): VerifiedPingRequest? {
        val body = rawBody.trim()
        if (!body.startsWith(REQ_PREFIX)) return null
        val rest = body.removePrefix(REQ_PREFIX)
        val parts = rest.split(':')
        if (parts.size < 3) return null
        val tsMin = parts[0].trim().toLongOrNull() ?: return null
        val nonce = parts[1].trim()
        val receivedTag = parts[2].trim()
        if (nonce.length < 6 || receivedTag.length < 20) return null

        val nowMin = System.currentTimeMillis() / 60_000L
        if (abs(nowMin - tsMin) > MAX_CLOCK_SKEW_MINUTES) {
            return null
        }

        // QP-ADV-003: Reject replayed (tsMin, nonce) tokens across the skew window.
        val prefs = context.getSharedPreferences(MainActivity.COVERT_PREFS, Context.MODE_PRIVATE)
        val replayKey = "$tsMin:$nonce"
        val existingSet = prefs.getStringSet("seen_sms_ping_nonces", emptySet()) ?: emptySet()
        if (existingSet.contains(replayKey)) {
            return null
        }

        val keys = NativeBlackBoxAudioHelper.loadUnsealedCircleKeys(context)
        if (keys.length() == 0) return null
        val receivedBytes = receivedTag.toByteArray(Charsets.UTF_8)

        for (i in 0 until keys.length()) {
            val entry = keys.optJSONObject(i) ?: continue
            val keyB64 = entry.optString("key_b64").trim()
            if (keyB64.isEmpty()) continue
            val expected = computeMac128(keyB64, "REQ:$tsMin:$nonce") ?: continue
            if (MessageDigest.isEqual(expected.toByteArray(Charsets.UTF_8), receivedBytes)) {
                val pruned = existingSet
                    .filter { k ->
                        val kTs = k.substringBefore(':').toLongOrNull() ?: 0L
                        abs(nowMin - kTs) <= MAX_CLOCK_SKEW_MINUTES + 1L
                    }
                    .toMutableSet()
                pruned.add(replayKey)
                prefs.edit().putStringSet("seen_sms_ping_nonces", pruned).apply()
                return VerifiedPingRequest(keyB64, tsMin, nonce)
            }
        }
        return null
    }

    fun verifyPingReplyTag(
        context: Context,
        corePayload: String,
        nonce: String,
        receivedTag: String,
    ): Boolean {
        if (nonce.length < 6 || receivedTag.length < 20) return false
        val keys = NativeBlackBoxAudioHelper.loadUnsealedCircleKeys(context)
        if (keys.length() == 0) return false
        val receivedBytes = receivedTag.toByteArray(Charsets.UTF_8)
        for (i in 0 until keys.length()) {
            val entry = keys.optJSONObject(i) ?: continue
            val keyB64 = entry.optString("key_b64").trim()
            if (keyB64.isEmpty()) continue
            val expected = computeMac128(keyB64, "RES:$corePayload:$nonce") ?: continue
            if (MessageDigest.isEqual(expected.toByteArray(Charsets.UTF_8), receivedBytes)) {
                return true
            }
        }
        return false
    }

    fun parsePingReply(context: Context, rawBody: String): JSONObject? {
        val body = rawBody.trim()
        if (!body.startsWith(RES_PREFIX)) return null
        val rest = body.removePrefix(RES_PREFIX)
        val segments = rest.split('|')
        if (segments.size < 4) return null

        val coordField = segments[0].trim()
        val batField = segments[1].trim()
        val nonce = segments[2].trim()
        val macTag = segments[3].trim()

        // QP-ADV-019: Require valid 128-bit HMAC under a local circle key.
        if (!verifyPingReplyTag(context, "$coordField|$batField", nonce, macTag)) {
            return null
        }

        var batteryPct: Int? = null
        if (batField.startsWith("Bat:", ignoreCase = true)) {
            val num = batField.substring(4).replace("%", "").trim().toIntOrNull()
            if (num != null && num in 0..100) {
                batteryPct = num
            }
        }

        if (coordField == "NO_GPS") {
            return JSONObject().apply {
                put("noGps", true)
                if (batteryPct != null) put("batteryPercent", batteryPct)
                put("rawMessage", body)
            }
        }

        val coordParts = coordField.split(',')
        if (coordParts.size != 2) return null
        val lat = coordParts[0].trim().toDoubleOrNull() ?: return null
        val lng = coordParts[1].trim().toDoubleOrNull() ?: return null
        if (lat !in -90.0..90.0 || lng !in -180.0..180.0) return null

        return JSONObject().apply {
            put("noGps", false)
            put("latitude", lat)
            put("longitude", lng)
            if (batteryPct != null) put("batteryPercent", batteryPct)
            put("rawMessage", body)
        }
    }
}

/**
 * Listens for authenticated ShieldPulse offline SMS location pings (`SP-LOC-REQ:`)
 * and location replies (`SP-LOC-RES:`) so Guardians and Protected members can
 * retrieve real GPS coordinates over pure 2G/GSM cellular SMS with ZERO internet.
 */
class SmsLocationPingReceiver : BroadcastReceiver() {
    companion object {
        private const val RATE_LIMIT_MS = 45_000L
        private const val CHANNEL_ID = "shieldpulse_safety_alerts"
        private val workerExecutor = Executors.newCachedThreadPool()
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val messages = try {
            Telephony.Sms.Intents.getMessagesFromIntent(intent)
        } catch (_: Exception) {
            null
        } ?: return
        if (messages.isEmpty()) return

        // Group multi-part SMS segments by sender
        val bySender = linkedMapOf<String, StringBuilder>()
        for (msg in messages) {
            val sender = msg.originatingAddress?.trim().orEmpty()
            val text = msg.messageBody ?: ""
            if (sender.isEmpty() || text.isEmpty()) continue
            bySender.getOrPut(sender) { StringBuilder() }.append(text)
        }

        for ((sender, bodyBuilder) in bySender) {
            val fullBody = bodyBuilder.toString().trim()
            when {
                fullBody.startsWith(SmsLocationPingProtocol.REQ_PREFIX) -> {
                    handleIncomingPingRequest(context, sender, fullBody)
                }
                fullBody.startsWith(SmsLocationPingProtocol.RES_PREFIX) -> {
                    handleIncomingPingReply(context, sender, fullBody)
                }
            }
        }
    }

    private fun handleIncomingPingRequest(
        context: Context,
        sender: String,
        fullBody: String,
    ) {
        val prefs = context.getSharedPreferences(MainActivity.COVERT_PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("offline_sms_ping_enabled", false)) {
            return
        }

        val now = System.currentTimeMillis()
        val lastReplyMs = prefs.getLong("last_sms_ping_reply_ms", 0L)
        if (now - lastReplyMs < RATE_LIMIT_MS) {
            return
        }

        val verified = SmsLocationPingProtocol.verifyPingRequest(context, fullBody) ?: return
        prefs.edit().putLong("last_sms_ping_reply_ms", now).apply()

        val pendingResult = goAsync()
        val appCtx = context.applicationContext
        val simSlot = prefs.getInt("offline_sms_sim_slot", 1)

        workerExecutor.execute {
            val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
            val wakeLock = try {
                pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "quietpane:sms_loc_ping_lock")
                    ?.apply { acquire(14_000L) }
            } catch (_: Exception) {
                null
            }
            try {
                val loc = acquireFreshOrLastLocation(appCtx)
                val batteryPct = readBatteryPercent(appCtx)
                val batPart = if (batteryPct != null) "Bat:${batteryPct}%" else "Bat:--"
                val coordField = if (loc != null) {
                    String.format(Locale.US, "%.5f,%.5f", loc.latitude, loc.longitude)
                } else {
                    "NO_GPS"
                }
                val core = "$coordField|$batPart"
                val macTag = SmsLocationPingProtocol.computeMac128(
                    verified.circleKeyB64,
                    "RES:$core:${verified.nonce}",
                ) ?: return@execute
                val replyBody = if (loc != null) {
                    "${SmsLocationPingProtocol.RES_PREFIX}$core|${verified.nonce}|$macTag|https://maps.google.com/?q=$coordField"
                } else {
                    "${SmsLocationPingProtocol.RES_PREFIX}$core|${verified.nonce}|$macTag"
                }

                val sent = OfflineSmsHelper.sendSms(appCtx, sender, replyBody, simSlot)
                if (sent) {
                    showLocalNotification(
                        context = appCtx,
                        notificationId = 8401,
                        title = "Offline location shared via SMS",
                        body = "A trusted circle member ($sender) requested your offline GPS via SMS — replied with your location.",
                    )
                }
            } catch (_: Exception) {
            } finally {
                try {
                    if (wakeLock?.isHeld == true) wakeLock.release()
                } catch (_: Exception) {
                }
                try {
                    pendingResult.finish()
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun handleIncomingPingReply(
        context: Context,
        sender: String,
        fullBody: String,
    ) {
        val parsed = SmsLocationPingProtocol.parsePingReply(context, fullBody) ?: return
        val batteryPct = if (parsed.has("batteryPercent")) parsed.optInt("batteryPercent") else null
        val batLabel = if (batteryPct != null) " • Bat $batteryPct%" else ""
        if (parsed.optBoolean("noGps", false)) {
            showLocalNotification(
                context = context.applicationContext,
                notificationId = 8402,
                title = "Offline SMS Reply (No GPS)",
                body = "From $sender$batLabel: device reachable via SMS, GPS currently unavailable.",
            )
            return
        }
        val lat = parsed.optDouble("latitude")
        val lng = parsed.optDouble("longitude")
        val timestampMs = System.currentTimeMillis()

        parsed.put("senderPhone", sender)
        parsed.put("receivedAtMs", timestampMs)

        val prefs = context.getSharedPreferences(MainActivity.COVERT_PREFS, Context.MODE_PRIVATE)
        prefs.edit().putString("last_sms_loc_reply_json", parsed.toString()).apply()

        MainActivity.dispatchSmsLocationReply(
            senderPhone = sender,
            latitude = lat,
            longitude = lng,
            batteryPercent = batteryPct,
            receivedAtMs = timestampMs,
        )

        showLocalNotification(
            context = context.applicationContext,
            notificationId = 8402,
            title = "Offline Location Received",
            body = String.format(
                Locale.US,
                "From %s: %.5f, %.5f%s (via SMS)",
                sender,
                lat,
                lng,
                batLabel,
            ),
        )
    }

    private fun acquireFreshOrLastLocation(context: Context): Location? {
        val fineGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        val coarseGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        if (!fineGranted && !coarseGranted) return null

        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return null

        // Try a fresh satellite GPS fix (works with zero internet, 7s timeout) on API 30+
        if (fineGranted && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
        ) {
            try {
                val latch = CountDownLatch(1)
                var fresh: Location? = null
                val cancelSignal = CancellationSignal()
                lm.getCurrentLocation(
                    LocationManager.GPS_PROVIDER,
                    cancelSignal,
                    workerExecutor,
                ) { location ->
                    fresh = location
                    latch.countDown()
                }
                if (!latch.await(7, TimeUnit.SECONDS)) {
                    cancelSignal.cancel()
                }
                if (fresh != null) return fresh
            } catch (_: Exception) {
            }
        }

        // Fallback to newest cached GPS or network fix
        return try {
            val candidates = mutableListOf<Location>()
            if (fineGranted) {
                lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)?.let(candidates::add)
            }
            lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)?.let(candidates::add)
            candidates.maxByOrNull { it.time }
        } catch (_: Exception) {
            null
        }
    }

    private fun readBatteryPercent(context: Context): Int? {
        return try {
            val intent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
            if (level >= 0 && scale > 0) {
                ((level * 100.0) / scale).toInt().coerceIn(0, 100)
            } else {
                val bm = context.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                val cap = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                if (cap in 0..100) cap else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun showLocalNotification(
        context: Context,
        notificationId: Int,
        title: String,
        body: String,
    ) {
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val existing = nm.getNotificationChannel(CHANNEL_ID)
                if (existing == null) {
                    nm.createNotificationChannel(
                        NotificationChannel(
                            CHANNEL_ID,
                            "ShieldPulse Safety & Zone Alerts",
                            NotificationManager.IMPORTANCE_HIGH,
                        ),
                    )
                }
            }
            val notif = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setAutoCancel(true)
                .build()
            nm.notify(notificationId, notif)
        } catch (_: Exception) {
        }
    }
}

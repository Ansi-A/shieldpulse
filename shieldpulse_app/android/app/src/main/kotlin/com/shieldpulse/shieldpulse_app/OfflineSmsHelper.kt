package com.shieldpulse.shieldpulse_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import androidx.core.content.ContextCompat
import java.util.Locale

/**
 * Shared Dual-SIM offline GSM SMS sender and last-known GPS link helper.
 *
 * Used by both [MainActivity] (foreground manual SOS / covert combo) and
 * [QuietpaneHardwareTriggerService] (app-closed / black-screen covert combo)
 * so offline cellular SMS fallback works uniformly across every trigger path.
 */
object OfflineSmsHelper {
    /**
     * Sends a direct cellular SMS via the device's own SIM card (zero external APIs).
     *
     * @param preferredSimSlot `0` = SIM 1, `1` = SIM 2, `-1` = System default SMS SIM.
     */
    fun sendSms(
        context: Context,
        phoneNumber: String,
        message: String,
        preferredSimSlot: Int = -1,
    ): Boolean {
        val hasSmsPerm = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.SEND_SMS,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasSmsPerm) return false

        val target = phoneNumber.trim()
        val body = message.trim()
        if (target.isEmpty() || body.isEmpty()) return false

        val dispatchWith: (Int) -> Boolean = { slot ->
            try {
                val smsManager = resolveSmsManager(context, slot)
                val parts = smsManager.divideMessage(body)
                if (parts.size > 1) {
                    smsManager.sendMultipartTextMessage(target, null, parts, null, null)
                } else {
                    smsManager.sendTextMessage(target, null, body, null, null)
                }
                true
            } catch (_: Exception) {
                false
            }
        }
        return if (dispatchWith(preferredSimSlot)) {
            true
        } else if (preferredSimSlot >= 0) {
            // Retry once with the system default SMS SIM if the preferred slot fails.
            dispatchWith(-1)
        } else {
            false
        }
    }

    /**
     * Sends an offline SMS to multiple deduplicated emergency numbers via the
     * preferred SIM slot. Returns the number of recipients accepted for dispatch.
     */
    fun sendSmsToMany(
        context: Context,
        phoneNumbers: List<String>,
        message: String,
        preferredSimSlot: Int = -1,
    ): Int {
        val uniqueTargets = phoneNumbers
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        var sentCount = 0
        for (target in uniqueTargets) {
            if (sendSms(context, target, message, preferredSimSlot)) {
                sentCount++
            }
        }
        return sentCount
    }

    /**
     * Queries Android's SubscriptionManager for active inserted SIM cards so
     * the user can identify and pick the exact SIM slot (e.g. SIM 1 · Jazz, SIM 2 · Zong).
     */
    fun getAvailableSims(context: Context): List<Map<String, Any>> {
        val hasPhoneState = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.READ_PHONE_STATE,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasPhoneState) return emptyList()

        return try {
            val subManager =
                context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager
                    ?: return emptyList()
            val list = subManager.activeSubscriptionInfoList ?: return emptyList()
            list.sortedBy { it.simSlotIndex }.map { info ->
                val carrier = info.carrierName?.toString()?.trim().orEmpty()
                val display = info.displayName?.toString()?.trim().orEmpty()
                mapOf(
                    "slotIndex" to info.simSlotIndex,
                    "displayName" to if (display.isNotEmpty()) display else carrier,
                    "carrierName" to if (carrier.isNotEmpty()) carrier else display,
                    "subscriptionId" to info.subscriptionId,
                )
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun resolveSmsManager(context: Context, preferredSimSlot: Int): SmsManager {
        val defaultManager: SmsManager = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION")
            SmsManager.getDefault()
        }

        if (preferredSimSlot < 0) {
            return defaultManager
        }

        val hasPhoneState = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.READ_PHONE_STATE,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasPhoneState) {
            return defaultManager
        }

        return try {
            val subManager =
                context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager
            val subInfo = subManager?.activeSubscriptionInfoList?.firstOrNull {
                it.simSlotIndex == preferredSimSlot
            } ?: return defaultManager

            val subId = subInfo.subscriptionId
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                defaultManager.createForSubscriptionId(subId)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getSmsManagerForSubscriptionId(subId)
            }
        } catch (_: Exception) {
            defaultManager
        }
    }

    /**
     * Reads the newest cached Android GPS/network fix (if permitted) and returns
     * a ready-to-append Google Maps URL fragment, or an empty string otherwise.
     */
    fun readLastKnownGpsLink(context: Context): String {
        val fineGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        val coarseGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        if (!fineGranted && !coarseGranted) return ""

        return try {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                ?: return ""
            val candidates = mutableListOf<Location>()
            if (fineGranted) {
                lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)?.let(candidates::add)
            }
            lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)?.let(candidates::add)
            val best = candidates.maxByOrNull { it.time } ?: return ""
            String.format(
                Locale.US,
                " Last GPS: https://maps.google.com/?q=%.5f,%.5f",
                best.latitude,
                best.longitude,
            )
        } catch (_: Exception) {
            ""
        }
    }
}

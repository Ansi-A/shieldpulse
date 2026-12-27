package com.shieldpulse.shieldpulse_app

import android.os.SystemClock
import android.view.KeyEvent

/**
 * Shared thread-safe detector for the exact covert SOS hardware combo:
 *   Volume Down x3 -> Volume Up x1, all 4 presses within 2100 ms (2.1s).
 *
 * Shared across [MainActivity] and [QuietpaneHardwareTriggerService] so a
 * single physical combo never double-fires when both are active.
 */
object CovertComboDetector {
    private const val COMBO_WINDOW_MS = 2100L
    private const val TRIGGER_COOLDOWN_MS = 16_000L
    private const val SAME_KEY_DEDUP_MS = 40L

    private val volDownTimestamps = ArrayDeque<Long>()
    private var lastTriggerMs = 0L
    private var lastKeyMs = 0L
    private var lastKeyCode = -1

    @Synchronized
    fun onKeyEvent(event: KeyEvent): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN || event.repeatCount != 0) {
            return false
        }
        return onVolumeKeyCode(event.keyCode)
    }

    @Synchronized
    fun onVolumeKeyCode(keyCode: Int): Boolean {
        if (keyCode != KeyEvent.KEYCODE_VOLUME_DOWN && keyCode != KeyEvent.KEYCODE_VOLUME_UP) {
            return false
        }
        val now = SystemClock.elapsedRealtime()
        // Deduplicate if both Accessibility onKeyEvent and MediaSession VolumeProvider
        // observe the exact same physical button press within 40 ms.
        if (keyCode == lastKeyCode && now - lastKeyMs < SAME_KEY_DEDUP_MS) {
            return false
        }
        lastKeyCode = keyCode
        lastKeyMs = now

        // Prune presses older than 2.1s
        while (volDownTimestamps.isNotEmpty() && now - volDownTimestamps.first() > COMBO_WINDOW_MS) {
            volDownTimestamps.removeFirst()
        }

        return when (keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> {
                volDownTimestamps.addLast(now)
                // Keep only the latest 3 Vol Down presses in the rolling window
                while (volDownTimestamps.size > 3) {
                    volDownTimestamps.removeFirst()
                }
                false
            }
            KeyEvent.KEYCODE_VOLUME_UP -> {
                if (volDownTimestamps.size >= 3 &&
                    now - volDownTimestamps.first() <= COMBO_WINDOW_MS &&
                    now - lastTriggerMs >= TRIGGER_COOLDOWN_MS
                ) {
                    volDownTimestamps.clear()
                    lastTriggerMs = now
                    true
                } else {
                    // Vol Up outside the exact 3x-Down + 1x-Up pattern resets cleanly
                    volDownTimestamps.clear()
                    false
                }
            }
            else -> false
        }
    }
}

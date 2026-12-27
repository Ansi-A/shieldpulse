package com.shieldpulse.shieldpulse_app

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Lightweight 50 Hz Android Accelerometer + Gyroscope rolling-window feature
 * extractor for ShieldPulse's on-device Fall / Crash Impact Detector
 * (`impact_detector_v1.json`).
 *
 * - Runs ONLY when the user explicitly opts in via Settings -> Fall & Crash Detection.
 * - Zero battery drain when stopped (`SensorManager.unregisterListener`).
 * - Computes the exact 14 orientation-invariant physics features over a 2.5s
 *   window whenever a candidate shock (`|a| >= 2.8g`) is observed, then emits
 *   the feature vector to Flutter for on-device LightGBM scoring.
 */
class ImpactSensorMonitor(
    context: Context,
    private val onCandidateWindow: (List<Double>) -> Unit,
    private val onLiveTelemetry: ((aMagG: Double, gyroRadS: Double, tiltDeg: Double) -> Unit)? = null,
) : SensorEventListener {

    companion object {
        private const val GRAVITY_MPS2 = 9.80665
        private const val TRIGGER_G_THRESHOLD = 2.8
        private const val FREEFALL_G_THRESHOLD = 0.45
        private const val WINDOW_DURATION_NS = 2_500_000_000L // 2.5 seconds
        private const val POST_IMPACT_WAIT_NS = 1_000_000_000L // 1.0 second after peak
        private const val TELEMETRY_INTERVAL_NS = 40_000_000L // ~25 Hz UI oscilloscope
        private const val BACKGROUND_BATCH_LATENCY_US = 200_000 // 200ms hardware FIFO batching (~20x fewer CPU wakeups)
        private const val GYRO_IDLE_SLEEP_NS = 120_000_000_000L // 2 minutes dead-still on desk -> sleep Gyro
        private const val STILL_DEV_G = 0.08
        private const val WAKE_DEV_G = 0.25
        private const val MAX_SAMPLES = 180
    }

    private data class ImuSample(
        val timestampNs: Long,
        val axG: Double,
        val ayG: Double,
        val azG: Double,
        val aMagG: Double,
        val gyroMagRadS: Double,
    )

    private val sensorManager =
        context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val accelSensor: Sensor? =
        sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val gyroSensor: Sensor? =
        sensorManager?.getDefaultSensor(Sensor.TYPE_GYROSCOPE)

    private val buffer = ArrayDeque<ImuSample>(MAX_SAMPLES)

    @Volatile
    private var isRunning = false
    @Volatile
    var telemetryEnabled: Boolean = false
    private var registeredWithBatching: Boolean = false
    private var gyroSleeping: Boolean = false
    private var stillSinceNs: Long = -1L
    private var latestGyroMagRadS = 0.0
    private var pendingPeakNs: Long = -1L
    private var lastTelemetryNs: Long = 0L
    private var intervalPeakG: Double = 1.0
    private var intervalMinG: Double = 1.0

    fun start(): Boolean {
        val wantBatching = !telemetryEnabled
        if (isRunning && registeredWithBatching == wantBatching) return true
        val sm = sensorManager ?: return false
        val accel = accelSensor ?: return false
        if (isRunning) {
            sm.unregisterListener(this)
        } else {
            buffer.clear()
            pendingPeakNs = -1L
            latestGyroMagRadS = 0.0
        }
        val batchLatencyUs = if (wantBatching) BACKGROUND_BATCH_LATENCY_US else 0
        val ok = sm.registerListener(
            this,
            accel,
            SensorManager.SENSOR_DELAY_GAME,
            batchLatencyUs,
        )
        if (ok && gyroSensor != null) {
            sm.registerListener(
                this,
                gyroSensor,
                SensorManager.SENSOR_DELAY_GAME,
                batchLatencyUs,
            )
        }
        isRunning = ok
        registeredWithBatching = wantBatching
        gyroSleeping = false
        stillSinceNs = -1L
        return ok
    }

    fun stop() {
        if (!isRunning) return
        sensorManager?.unregisterListener(this)
        buffer.clear()
        pendingPeakNs = -1L
        stillSinceNs = -1L
        gyroSleeping = false
        isRunning = false
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // No-op
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!isRunning) return
        when (event.sensor.type) {
            Sensor.TYPE_GYROSCOPE -> {
                val gx = event.values[0].toDouble()
                val gy = event.values[1].toDouble()
                val gz = event.values[2].toDouble()
                latestGyroMagRadS = sqrt(gx * gx + gy * gy + gz * gz)
            }
            Sensor.TYPE_ACCELEROMETER -> {
                val nowNs = event.timestamp
                val axG = event.values[0].toDouble() / GRAVITY_MPS2
                val ayG = event.values[1].toDouble() / GRAVITY_MPS2
                val azG = event.values[2].toDouble() / GRAVITY_MPS2
                val aMagG = sqrt(axG * axG + ayG * ayG + azG * azG)

                buffer.addLast(
                    ImuSample(
                        timestampNs = nowNs,
                        axG = axG,
                        ayG = ayG,
                        azG = azG,
                        aMagG = aMagG,
                        gyroMagRadS = latestGyroMagRadS,
                    )
                )

                val cutoffNs = nowNs - WINDOW_DURATION_NS
                while (buffer.size > MAX_SAMPLES ||
                    (buffer.isNotEmpty() && buffer.first().timestampNs < cutoffNs)
                ) {
                    buffer.removeFirst()
                }

                // Smart Desk-Idle Gyro Sleep: sleep the power-hungry Gyroscope ONLY
                // when phone sits dead-still on a desk/bed for >= 2 min, and wake it
                // immediately on pickup (0ms compromise on real falls/crashes).
                val devFrom1G = abs(aMagG - 1.0)
                if (!telemetryEnabled && gyroSensor != null) {
                    if (!gyroSleeping) {
                        if (devFrom1G < STILL_DEV_G) {
                            if (stillSinceNs < 0L) stillSinceNs = nowNs
                            else if ((nowNs - stillSinceNs) >= GYRO_IDLE_SLEEP_NS) {
                                sensorManager?.unregisterListener(this, gyroSensor)
                                gyroSleeping = true
                                latestGyroMagRadS = 0.0
                            }
                        } else {
                            stillSinceNs = -1L
                        }
                    } else if (devFrom1G > WAKE_DEV_G) {
                        val batchLatencyUs = if (registeredWithBatching) BACKGROUND_BATCH_LATENCY_US else 0
                        sensorManager?.registerListener(
                            this,
                            gyroSensor,
                            SensorManager.SENSOR_DELAY_GAME,
                            batchLatencyUs,
                        )
                        gyroSleeping = false
                        stillSinceNs = -1L
                    }
                } else if (gyroSleeping && gyroSensor != null) {
                    sensorManager?.registerListener(this, gyroSensor, SensorManager.SENSOR_DELAY_GAME, 0)
                    gyroSleeping = false
                    stillSinceNs = -1L
                }

                if (telemetryEnabled && onLiveTelemetry != null) {
                    if (aMagG > intervalPeakG) intervalPeakG = aMagG
                    if (aMagG < intervalMinG) intervalMinG = aMagG
                    if ((nowNs - lastTelemetryNs) >= TELEMETRY_INTERVAL_NS) {
                        lastTelemetryNs = nowNs
                        val displayG = if (intervalPeakG >= 1.8) {
                            intervalPeakG
                        } else if (intervalMinG < 0.65) {
                            intervalMinG
                        } else {
                            aMagG
                        }
                        val tiltDeg = acos((azG / max(aMagG, 0.01)).coerceIn(-1.0, 1.0)) * (180.0 / PI)
                        onLiveTelemetry.invoke(displayG, latestGyroMagRadS, tiltDeg)
                        intervalPeakG = aMagG
                        intervalMinG = aMagG
                    }
                }

                if (pendingPeakNs < 0L) {
                    if (aMagG >= TRIGGER_G_THRESHOLD) {
                        pendingPeakNs = nowNs
                    }
                } else if ((nowNs - pendingPeakNs) >= POST_IMPACT_WAIT_NS) {
                    val snapshot = buffer.toList()
                    pendingPeakNs = -1L
                    if (snapshot.size >= 20) {
                        val features = extractFeatures(snapshot)
                        onCandidateWindow(features)
                    }
                }
            }
        }
    }

    private fun extractFeatures(samples: List<ImuSample>): List<Double> {
        val n = samples.size
        var peakAccG = Double.NEGATIVE_INFINITY
        var minAccG = Double.POSITIVE_INFINITY
        var sumAcc = 0.0
        var peakIdx = 0
        var peakGyro = 0.0
        var sumGyro = 0.0
        var spikeCount = 0
        var maxJerk = 0.0
        var impactEnergy = 0.0

        for (i in 0 until n) {
            val s = samples[i]
            val a = s.aMagG
            if (a > peakAccG) {
                peakAccG = a
                peakIdx = i
            }
            if (a < minAccG) minAccG = a
            sumAcc += a
            if (s.gyroMagRadS > peakGyro) peakGyro = s.gyroMagRadS
            sumGyro += s.gyroMagRadS
            if (a > 2.5) spikeCount++

            if (i > 0) {
                val dtSec = ((s.timestampNs - samples[i - 1].timestampNs) / 1_000_000_000.0)
                    .coerceIn(0.004, 0.25)
                val jerk = abs(a - samples[i - 1].aMagG) / dtSec
                if (jerk > maxJerk) maxJerk = jerk
                val diff = a - 1.0
                impactEnergy += (diff * diff) * dtSec
            }
        }

        val meanAccG = sumAcc / n
        var varSum = 0.0
        for (s in samples) {
            val d = s.aMagG - meanAccG
            varSum += d * d
        }
        val stdAccG = sqrt(varSum / n)
        val meanGyro = sumGyro / n

        // Freefall duration (longest contiguous low-G run before peak impact, in ms).
        var maxFreefallNs = 0L
        var runStartNs = -1L
        for (i in 0..peakIdx) {
            val s = samples[i]
            if (s.aMagG < FREEFALL_G_THRESHOLD) {
                if (runStartNs < 0L) runStartNs = s.timestampNs
                val dur = s.timestampNs - runStartNs
                if (dur > maxFreefallNs) maxFreefallNs = dur
            } else {
                runStartNs = -1L
            }
        }
        val freefallDurationMs = maxFreefallNs / 1_000_000.0

        val peakNs = samples[peakIdx].timestampNs

        // Post-impact stillness window: [peak + 300ms, peak + 1000ms]
        val postSamples = samples.filter {
            val dt = it.timestampNs - peakNs
            dt in 300_000_000L..1_100_000_000L
        }.ifEmpty { samples.subList(peakIdx, n) }

        val postMean = postSamples.map { it.aMagG }.average()
        var postVarSum = 0.0
        for (s in postSamples) {
            val d = s.aMagG - postMean
            postVarSum += d * d
        }
        val postStd = sqrt(postVarSum / max(1, postSamples.size))

        // Pre-impact orientation vector: [peak - 1000ms, peak - 250ms]
        val preSamples = samples.filter {
            val dt = peakNs - it.timestampNs
            dt in 250_000_000L..1_100_000_000L
        }.ifEmpty { samples.subList(0, max(1, peakIdx)) }

        val preAx = preSamples.map { it.axG }.average()
        val preAy = preSamples.map { it.ayG }.average()
        val preAz = preSamples.map { it.azG }.average()

        val postAx = postSamples.map { it.axG }.average()
        val postAy = postSamples.map { it.ayG }.average()
        val postAz = postSamples.map { it.azG }.average()

        val preNorm = sqrt(preAx * preAx + preAy * preAy + preAz * preAz)
        val postNorm = sqrt(postAx * postAx + postAy * postAy + postAz * postAz)
        val orientationChangeDeg = if (preNorm > 0.1 && postNorm > 0.1) {
            val cosTheta = ((preAx * postAx + preAy * postAy + preAz * postAz) /
                (preNorm * postNorm)).coerceIn(-1.0, 1.0)
            acos(cosTheta) * (180.0 / PI)
        } else {
            0.0
        }

        // Exact 14-feature order matching `impact_detector_v1.json`:
        return listOf(
            peakAccG,
            minAccG,
            meanAccG,
            stdAccG,
            maxJerk,
            impactEnergy,
            freefallDurationMs,
            postStd,
            postMean,
            peakGyro,
            meanGyro,
            orientationChangeDeg,
            spikeCount.toDouble(),
            0.0, // gps_speed_drop_kmh (enriched in Dart from live GPS if active)
        )
    }
}

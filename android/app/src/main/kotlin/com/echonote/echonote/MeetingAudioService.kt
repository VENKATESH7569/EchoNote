package com.echonote.echonote

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread
import kotlin.math.sqrt

object AudioBridge {
    var onAudioChunk: ((source: String, pcm16: ByteArray, rms: Double) -> Unit)? = null
    var onControlEvent: ((event: String) -> Unit)? = null
    @Volatile
    var isRunning: Boolean = false
    @Volatile
    var isPaused: Boolean = false
}

class MeetingAudioService : Service() {

    companion object {
        const val CHANNEL_ID = "echonote_meeting_listener"
        const val NOTIFICATION_ID = 4201
        const val ACTION_START = "com.echonote.ACTION_START"
        const val ACTION_STOP = "com.echonote.ACTION_STOP"
        const val ACTION_TOGGLE_PAUSE = "com.echonote.ACTION_TOGGLE_PAUSE"

        const val EXTRA_CAPTURE_MIC = "capture_mic"
        const val EXTRA_CAPTURE_SYSTEM = "capture_system"
        const val EXTRA_PROJECTION_CODE = "projection_code"
        const val EXTRA_PROJECTION_DATA = "projection_data"

        const val SAMPLE_RATE = 16000
        const val CHUNK_SAMPLES = 3200 // 200ms at 16kHz
    }

    private val running = AtomicBoolean(false)
    private val paused = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var wakeLock: PowerManager.WakeLock? = null
    private var mediaProjection: MediaProjection? = null
    private var micRecord: AudioRecord? = null
    private var sysRecord: AudioRecord? = null
    private var micThread: Thread? = null
    private var sysThread: Thread? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopCaptureInternal(notifyFlutter = true)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_PAUSE -> {
                val nowPaused = !paused.get()
                paused.set(nowPaused)
                AudioBridge.isPaused = nowPaused
                updateNotification(if (nowPaused) "Paused meeting listener" else "Listening to meeting in background")
                mainHandler.post {
                    AudioBridge.onControlEvent?.invoke(if (nowPaused) "paused" else "resumed")
                }
                return START_STICKY
            }
            ACTION_START, null -> {
                if (running.get()) {
                    return START_STICKY
                }
                val captureMic = intent?.getBooleanExtra(EXTRA_CAPTURE_MIC, true) ?: true
                val captureSystem = intent?.getBooleanExtra(EXTRA_CAPTURE_SYSTEM, false) ?: false
                val projCode = intent?.getIntExtra(EXTRA_PROJECTION_CODE, Activity.RESULT_CANCELED)
                    ?: Activity.RESULT_CANCELED
                @Suppress("DEPRECATION")
                val projData: Intent? = intent?.getParcelableExtra(EXTRA_PROJECTION_DATA)

                startForegroundCompat(
                    captureMic = captureMic,
                    hasProjection = (captureSystem && projCode == Activity.RESULT_OK && projData != null)
                )
                startCapture(captureMic, captureSystem, projCode, projData)
                return START_STICKY
            }
        }
        return START_STICKY
    }

    private fun startForegroundCompat(captureMic: Boolean, hasProjection: Boolean) {
        val notification = buildNotification("Listening to meeting in background")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            var serviceTypes = 0
            if (captureMic) {
                serviceTypes = serviceTypes or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            if (hasProjection) {
                serviceTypes = serviceTypes or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            }
            if (serviceTypes == 0) {
                serviceTypes = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            startForeground(NOTIFICATION_ID, notification, serviceTypes)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun startCapture(
        captureMic: Boolean,
        captureSystem: Boolean,
        projCode: Int,
        projData: Intent?
    ) {
        running.set(true)
        paused.set(false)
        AudioBridge.isRunning = true
        AudioBridge.isPaused = false

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "EchoNote::MeetingListenerLock").apply {
            acquire(6 * 60 * 60 * 1000L) // up to 6 hours
        }

        if (captureSystem && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            projCode == Activity.RESULT_OK && projData != null
        ) {
            try {
                val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                mediaProjection = mgr.getMediaProjection(projCode, projData)
                mediaProjection?.let { proj ->
                    startSystemPlaybackCapture(proj)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    AudioBridge.onControlEvent?.invoke("system_capture_unavailable:${e.message}")
                }
            }
        }

        if (captureMic) {
            startMicrophoneCapture()
        }

        mainHandler.post {
            AudioBridge.onControlEvent?.invoke("started")
        }
    }

    private fun startMicrophoneCapture() {
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(CHUNK_SAMPLES * 4)

        try {
            val source = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                MediaRecorder.AudioSource.VOICE_COMMUNICATION
            } else {
                MediaRecorder.AudioSource.MIC
            }
            micRecord = AudioRecord(
                source,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                minBuf
            )
            if (micRecord?.state != AudioRecord.STATE_INITIALIZED) {
                micRecord?.release()
                micRecord = AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    minBuf
                )
            }
            micRecord?.startRecording()
            micThread = thread(name = "EchoNote-MicCapture") {
                readLoop(micRecord, "mic")
            }
        } catch (e: SecurityException) {
            mainHandler.post {
                AudioBridge.onControlEvent?.invoke("mic_permission_denied")
            }
        } catch (e: Exception) {
            mainHandler.post {
                AudioBridge.onControlEvent?.invoke("mic_error:${e.message}")
            }
        }
    }

    private fun startSystemPlaybackCapture(projection: MediaProjection) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(CHUNK_SAMPLES * 4)

        try {
            val config = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()

            val format = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(SAMPLE_RATE)
                .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .build()

            sysRecord = AudioRecord.Builder()
                .setAudioFormat(format)
                .setBufferSizeInBytes(minBuf)
                .setAudioPlaybackCaptureConfig(config)
                .build()

            if (sysRecord?.state == AudioRecord.STATE_INITIALIZED) {
                sysRecord?.startRecording()
                sysThread = thread(name = "EchoNote-SysCapture") {
                    readLoop(sysRecord, "system")
                }
            }
        } catch (e: Exception) {
            mainHandler.post {
                AudioBridge.onControlEvent?.invoke("system_capture_error:${e.message}")
            }
        }
    }

    private fun readLoop(record: AudioRecord?, source: String) {
        if (record == null) return
        val buffer = ShortArray(CHUNK_SAMPLES)
        while (running.get()) {
            val read = record.read(buffer, 0, buffer.size)
            if (read > 0 && !paused.get()) {
                val bytes = ByteArray(read * 2)
                var sumSq = 0.0
                for (i in 0 until read) {
                    val sample = buffer[i].toInt()
                    bytes[i * 2] = (sample and 0xFF).toByte()
                    bytes[i * 2 + 1] = ((sample shr 8) and 0xFF).toByte()
                    val norm = sample / 32768.0
                    sumSq += norm * norm
                }
                val rms = sqrt(sumSq / read)
                mainHandler.post {
                    AudioBridge.onAudioChunk?.invoke(source, bytes, rms)
                }
            } else if (read < 0) {
                break
            } else {
                Thread.sleep(20)
            }
        }
    }

    private fun stopCaptureInternal(notifyFlutter: Boolean) {
        running.set(false)
        paused.set(false)
        AudioBridge.isRunning = false
        AudioBridge.isPaused = false

        try { micRecord?.stop() } catch (_: Exception) {}
        try { micRecord?.release() } catch (_: Exception) {}
        micRecord = null

        try { sysRecord?.stop() } catch (_: Exception) {}
        try { sysRecord?.release() } catch (_: Exception) {}
        sysRecord = null

        try { mediaProjection?.stop() } catch (_: Exception) {}
        mediaProjection = null

        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Exception) {}
        wakeLock = null

        if (notifyFlutter) {
            mainHandler.post {
                AudioBridge.onControlEvent?.invoke("stopped")
            }
        }
    }

    override fun onDestroy() {
        stopCaptureInternal(notifyFlutter = false)
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "EchoNote Meeting Listener",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Background meeting audio capture and note-taking"
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(channel)
        }
    }

    private fun updateNotification(text: String) {
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIFICATION_ID, buildNotification(text))
    }

    private fun buildNotification(contentText: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this, 0, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val pauseIntent = Intent(this, MeetingAudioService::class.java).apply {
            action = ACTION_TOGGLE_PAUSE
        }
        val pausePending = PendingIntent.getService(
            this, 1, pauseIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, MeetingAudioService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this, 2, stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("EchoNote")
            .setContentText(contentText)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setContentIntent(openPending)
            .addAction(
                android.R.drawable.ic_media_pause,
                if (paused.get()) "Resume" else "Pause",
                pausePending
            )
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Stop & Save",
                stopPending
            )
            .build()
    }
}

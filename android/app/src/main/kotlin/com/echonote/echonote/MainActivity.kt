package com.echonote.echonote

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.echonote/audio"
        private const val AUDIO_STREAM_CHANNEL = "com.echonote/audio_stream"
        private const val EVENT_CHANNEL = "com.echonote/audio_events"
        private const val REQ_MEDIA_PROJECTION = 5001
    }

    private var audioSink: EventChannel.EventSink? = null
    private var eventSink: EventChannel.EventSink? = null
    private var pendingStartArgs: Map<*, *>? = null
    private var pendingStartResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_STREAM_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioSink = events
                    AudioBridge.onAudioChunk = { source, pcm16, rms ->
                        audioSink?.success(
                            mapOf(
                                "source" to source,
                                "pcm16" to pcm16,
                                "rms" to rms
                            )
                        )
                    }
                }

                override fun onCancel(arguments: Any?) {
                    audioSink = null
                    AudioBridge.onAudioChunk = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    AudioBridge.onControlEvent = { evt ->
                        eventSink?.success(evt)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                    AudioBridge.onControlEvent = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startCapture" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                        val captureMic = args["captureMic"] as? Boolean ?: true
                        val captureSystem = args["captureSystem"] as? Boolean ?: false

                        if (!captureMic && !captureSystem) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        if (captureSystem && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                            pendingStartArgs = args
                            pendingStartResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(mgr.createScreenCaptureIntent(), REQ_MEDIA_PROJECTION)
                        } else if (captureMic) {
                            launchService(true, false, Activity.RESULT_CANCELED, null)
                            result.success(true)
                        } else {
                            // System-only audio capture requires Android 10+ (API 29).
                            result.success(false)
                        }
                    }
                    "stopCapture" -> {
                        val stopIntent = Intent(this, MeetingAudioService::class.java).apply {
                            action = MeetingAudioService.ACTION_STOP
                        }
                        startService(stopIntent)
                        result.success(true)
                    }
                    "pauseCapture" -> {
                        if (!AudioBridge.isPaused) {
                            val intent = Intent(this, MeetingAudioService::class.java).apply {
                                action = MeetingAudioService.ACTION_TOGGLE_PAUSE
                            }
                            startService(intent)
                        }
                        result.success(true)
                    }
                    "resumeCapture" -> {
                        if (AudioBridge.isPaused) {
                            val intent = Intent(this, MeetingAudioService::class.java).apply {
                                action = MeetingAudioService.ACTION_TOGGLE_PAUSE
                            }
                            startService(intent)
                        }
                        result.success(true)
                    }
                    "isCapturing" -> {
                        result.success(AudioBridge.isRunning)
                    }
                    "getCapabilities" -> {
                        result.success(
                            mapOf(
                                "platform" to "android",
                                "supportsSystemLoopback" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q),
                                "supportsTray" to false,
                                "supportsBackgroundService" to true
                            )
                        )
                    }
                    "moveToBackground" -> {
                        moveTaskToBack(true)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun launchService(
        captureMic: Boolean,
        captureSystem: Boolean,
        projCode: Int,
        projData: Intent?
    ) {
        val intent = Intent(this, MeetingAudioService::class.java).apply {
            action = MeetingAudioService.ACTION_START
            putExtra(MeetingAudioService.EXTRA_CAPTURE_MIC, captureMic)
            putExtra(MeetingAudioService.EXTRA_CAPTURE_SYSTEM, captureSystem)
            putExtra(MeetingAudioService.EXTRA_PROJECTION_CODE, projCode)
            if (projData != null) {
                putExtra(MeetingAudioService.EXTRA_PROJECTION_DATA, projData)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_MEDIA_PROJECTION) {
            val args = pendingStartArgs
            val res = pendingStartResult
            pendingStartArgs = null
            pendingStartResult = null

            val captureMic = args?.get("captureMic") as? Boolean ?: true
            val granted = (resultCode == Activity.RESULT_OK && data != null)
            if (!granted && !captureMic) {
                // User chose System Audio Only and cancelled system playback permission.
                res?.success(false)
                return
            }
            // Fall back to mic-only when System + Mic was chosen and playback capture was declined.
            launchService(captureMic, granted, resultCode, data)
            res?.success(true)
        }
    }
}

package com.trexz.youtube_player_app

import android.app.PictureInPictureParams
import android.content.Context
import android.content.res.Configuration
import android.media.AudioManager
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val PIP_CHANNEL = "com.trexz.dplayer/pip"
    private val SYSTEM_CHANNEL = "com.trexz.dplayer/system"

    private var pipChannel: MethodChannel? = null
    private var isPipAllowed = false
    private var isInPipMode = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        pipChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PIP_CHANNEL
        )
        pipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "enterPip" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val params = PictureInPictureParams.Builder()
                            .setAspectRatio(Rational(16, 9))
                            .build()
                        enterPictureInPictureMode(params)
                        result.success(true)
                    } else {
                        result.error("UNSUPPORTED", "PiP requires Android 8+", null)
                    }
                }
                // Flutter tells Android whether auto-PiP (Home button) is
                // wanted, i.e. whether a video is currently loaded.
                "setPipAllowed" -> {
                    isPipAllowed = call.argument<Boolean>("allowed") ?: false
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // Volume / brightness gestures of the player.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SYSTEM_CHANNEL
        ).setMethodCallHandler { call, result ->
            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            when (call.method) {
                "setVolume" -> {
                    val level = (call.argument<Number>("volume") ?: 50).toInt()
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    audio.setStreamVolume(
                        AudioManager.STREAM_MUSIC,
                        (level.coerceIn(0, 100) / 100.0 * max).roundToInt(),
                        0
                    )
                    result.success(true)
                }
                "getVolume" -> {
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val current = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
                    result.success(if (max > 0) current * 100.0 / max else 0.0)
                }
                "setBrightness" -> {
                    val value = (call.argument<Number>("brightness") ?: 1.0).toDouble()
                    val attributes = window.attributes
                    attributes.screenBrightness = value.coerceIn(0.01, 1.0).toFloat()
                    window.attributes = attributes
                    result.success(true)
                }
                "getBrightness" -> {
                    result.success(window.attributes.screenBrightness.toDouble())
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Auto-enter PiP saat user tekan home, hanya jika ada video aktif.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isPipAllowed && !isInPipMode) {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        isInPipMode = isInPictureInPictureMode
        // Beri tahu Flutter agar hanya pemutar video yang ditampilkan dan
        // playback tidak dijeda selama mode PiP.
        pipChannel?.invokeMethod("pipModeChanged", isInPictureInPictureMode)
    }
}

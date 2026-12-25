package com.trexz.youtube_player_app

import android.Manifest
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.Rational
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    companion object {
        private const val PIP_CHANNEL = "com.trexz.dplayer/pip"
        private const val SYSTEM_CHANNEL = "com.trexz.dplayer/system"
        private const val ACTION_PIP_TOGGLE = "com.trexz.youtube_player_app.PIP_TOGGLE_PLAYBACK"
        const val ACTION_MEDIA_SESSION_COMMAND = "com.trexz.youtube_player_app.MEDIA_SESSION_COMMAND"
        const val EXTRA_MEDIA_COMMAND = "media_command"
        private const val PIP_TOGGLE_REQUEST_CODE = 1001
        private const val PIP_ENTER_FALLBACK_MS = 1000L
        private const val BACKGROUND_VISIBILITY_INTERVAL_MS = 1500L
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1002
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var pipChannel: MethodChannel? = null
    private var isPipAllowed = false
    private var isInPipMode = false
    private var isEnteringPip = false
    private var isPlaying = false
    private var videoTitle = "dPlayer"
    private var mediaPlayFallbackGeneration = 0
    private var isActivityInForeground = false
    private var backgroundPlaybackServiceStarted = false
    private var backgroundAudioStatus = ""
    private var backgroundVisibilityOverride = false
    private var notificationPermissionRequested = false
    private var receiverRegistered = false

    private val backgroundVisibilityRunnable = object : Runnable {
        override fun run() {
            if (!backgroundVisibilityOverride) return
            applyBackgroundVisibilityOverride(true)
            mainHandler.postDelayed(this, BACKGROUND_VISIBILITY_INTERVAL_MS)
        }
    }

    private val pipEnterFallbackRunnable = Runnable {
        if (!isInPipMode) {
            Log.d("BG_AUDIO", "PiP enter fallback cleared isEnteringPip")
            isEnteringPip = false
        }
    }

    /// Native PiP RemoteAction taps are forwarded to Flutter, which calls
    /// playVideo() / pauseVideo() on the YouTube player controller.
    private val pipToggleReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val receivedIntent = intent ?: return
            mainHandler.post {
                if (isFinishing || isDestroyed) return@post
                val channel = pipChannel
                try {
                    when (receivedIntent.action) {
                        ACTION_PIP_TOGGLE -> channel?.invokeMethod("pipTogglePlayback", null)
                        ACTION_MEDIA_SESSION_COMMAND -> {
                            val command = receivedIntent.getStringExtra(EXTRA_MEDIA_COMMAND)
                                ?: return@post
                            val prefs = getSharedPreferences(
                                MediaPlaybackService.PREFS_NAME,
                                Context.MODE_PRIVATE,
                            )
                            val state = mapOf<String, Any?>(
                                "command" to command,
                                "lastVideoId" to receivedIntent.getStringExtra(
                                    MediaPlaybackService.KEY_LAST_VIDEO_ID,
                                ).orEmpty().ifBlank {
                                    prefs.getString(MediaPlaybackService.KEY_LAST_VIDEO_ID, "").orEmpty()
                                },
                                "lastTitle" to receivedIntent.getStringExtra(
                                    MediaPlaybackService.KEY_LAST_TITLE,
                                ).orEmpty().ifBlank {
                                    prefs.getString(MediaPlaybackService.KEY_LAST_TITLE, "dPlayer").orEmpty()
                                },
                                "lastArtist" to receivedIntent.getStringExtra(
                                    MediaPlaybackService.KEY_LAST_ARTIST,
                                ).orEmpty().ifBlank {
                                    prefs.getString(
                                        MediaPlaybackService.KEY_LAST_ARTIST,
                                        "Background Play",
                                    ).orEmpty()
                                },
                                "lastPositionMs" to receivedIntent.getLongExtra(
                                    MediaPlaybackService.KEY_LAST_POSITION_MS,
                                    prefs.getLong(MediaPlaybackService.KEY_LAST_POSITION_MS, 0L),
                                ),
                            )
                            when (command) {
                                "play" -> {
                                    isPlaying = true
                                    backgroundAudioStatus = "BG: Playing"
                                }
                                "pause", "stop" -> {
                                    isPlaying = false
                                    backgroundAudioStatus = ""
                                }
                            }
                            syncBackgroundPlaybackState()
                            updatePipParams()
                            val method = when (command) {
                                "play" -> "remotePlay"
                                "pause" -> "remotePause"
                                "stop" -> "remoteStop"
                                "next" -> "remoteNext"
                                "previous" -> "remotePrevious"
                                else -> "mediaPlaybackAction"
                            }
                            Log.d(
                                "BG_AUDIO",
                                "dispatch media command=$command -> Flutter.$method",
                            )
                            channel?.invokeMethod(method, state)
                            // In the background the native background-audio
                            // service handles Play; never wake the WebView
                            // there (it would double-play or be blocked).
                            if (command == "play") {
                                if (isActivityInForeground || isInPipMode) {
                                    resumeWebViewVideoFallback()
                                } else {
                                    cancelWebViewVideoFallback()
                                }
                            } else {
                                cancelWebViewVideoFallback()
                            }
                        }
                    }
                } catch (_: Exception) {
                    // Flutter engine/channel may already be detached.
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        registerPipReceiver()
        // Android 13+: request notification permission as soon as the app
        // opens so the background media notification is not silently blocked.
        requestMediaNotificationPermission()
    }

    private fun clearEnteringPip(reason: String) {
        mainHandler.removeCallbacks(pipEnterFallbackRunnable)
        if (isEnteringPip) {
            Log.d("BG_AUDIO", "clear isEnteringPip reason=$reason")
        }
        isEnteringPip = false
    }

    private fun registerPipReceiver() {
        // Hindari registrasi ganda yang bisa membuat receiver bocor.
        if (receiverRegistered) return
        try {
            val filter = IntentFilter(ACTION_PIP_TOGGLE).apply {
                addAction(ACTION_MEDIA_SESSION_COMMAND)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(pipToggleReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(pipToggleReceiver, filter)
            }
            receiverRegistered = true
        } catch (e: Exception) {
            receiverRegistered = false
        }
    }

    override fun onDestroy() {
        cancelWebViewVideoFallback()
        isActivityInForeground = false
        isPlaying = false
        isPipAllowed = false
        syncBackgroundPlaybackState()
        mainHandler.removeCallbacks(backgroundVisibilityRunnable)
        mainHandler.removeCallbacks(pipEnterFallbackRunnable)
        isEnteringPip = false
        if (receiverRegistered) {
            try {
                unregisterReceiver(pipToggleReceiver)
            } catch (e: Exception) {
                // Receiver sudah tidak terdaftar / activity sedang teardown.
            }
            receiverRegistered = false
        }
        try {
            pipChannel?.setMethodCallHandler(null)
        } catch (_: Exception) {
            // Flutter engine may already be detached.
        }
        pipChannel = null
        super.onDestroy()
    }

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
                        result.success(enterPip())
                    } else {
                        result.error("UNSUPPORTED", "PiP requires Android 8+", null)
                    }
                }
                // Flutter tells Android whether auto-PiP (Home button) is
                // wanted, i.e. whether a video is currently loaded.
                "setPipAllowed" -> {
                    isPipAllowed = call.argument<Boolean>("allowed") ?: false
                    if (isPipAllowed) requestMediaNotificationPermission()
                    syncBackgroundPlaybackState()
                    updatePipParams()
                    result.success(true)
                }
                // Flutter mirrors the player state so auto-PiP and the PiP
                // action icon stay in sync with actual playback.
                "updatePipPlayback" -> {
                    isPlaying = call.argument<Boolean>("playing") ?: false
                    persistPlaybackState(call.arguments as? Map<*, *>)
                    syncBackgroundPlaybackState()
                    updatePipParams()
                    result.success(true)
                }
                "savePlaybackState" -> {
                    persistPlaybackState(call.arguments as? Map<*, *>)
                    if (backgroundPlaybackServiceStarted && isPlaying) {
                        updateBackgroundPlaybackService()
                    }
                    result.success(true)
                }
                "saveAudioPosition" -> {
                    val positionMs = (call.argument<Number>("positionMs") ?: 0)
                        .toLong().coerceAtLeast(0L)
                    try {
                        getSharedPreferences(
                            MediaPlaybackService.PREFS_NAME,
                            Context.MODE_PRIVATE,
                        ).edit()
                            .putLong(MediaPlaybackService.KEY_LAST_POSITION_MS, positionMs)
                            .apply()
                    } catch (_: Exception) {
                        // Position persistence failure must not crash playback.
                    }
                    try {
                        MediaPlaybackService.activeInstance?.updatePosition(positionMs)
                    } catch (_: Exception) {
                        // Service may already be stopping.
                    }
                    result.success(true)
                }
                "reportBackgroundPlaybackState" -> {
                    val args = call.arguments as? Map<*, *>
                    val playing = args?.get("playing") as? Boolean ?: false
                    val positionMs = (args?.get("positionMs") as? Number)?.toLong()
                    val error = args?.get("error")?.toString()
                    val processingState = args?.get("processingState")?.toString()
                    val active = MediaPlaybackService.activeInstance
                    if (active != null) {
                        active.updateDartPlaybackState(playing, positionMs, error)
                        Log.d(
                            "BG_AUDIO",
                            "Dart playback state -> service playing=$playing " +
                                "processingState=${processingState.orEmpty()} error=${error.orEmpty()}",
                        )
                    } else {
                        Log.d(
                            "BG_AUDIO",
                            "Dart playback state ignored (service inactive) " +
                                "playing=$playing processingState=${processingState.orEmpty()}",
                        )
                    }
                    result.success(true)
                }
                "startBackgroundPlaybackService" -> {
                    val args = call.arguments as? Map<*, *>
                    persistPlaybackState(args)
                    args?.get("status")?.toString()?.trim()?.take(120)?.let {
                        if (it.isNotEmpty()) backgroundAudioStatus = it
                    }
                    val started = startBackgroundPlaybackServiceFromFlutter()
                    result.success(started)
                }
                "updateBackgroundAudioStatus" -> {
                    val status = call.argument<String>("status").orEmpty().trim().take(120)
                    backgroundAudioStatus = status
                    pushBackgroundAudioStatus(status)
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

    private fun persistPlaybackState(arguments: Map<*, *>?) {
        if (arguments == null) return
        val prefs = getSharedPreferences(MediaPlaybackService.PREFS_NAME, Context.MODE_PRIVATE)
        val editor = prefs.edit()
        (arguments["videoId"] as? String)
            ?.takeIf { it.isNotBlank() }
            ?.let { editor.putString(MediaPlaybackService.KEY_LAST_VIDEO_ID, it) }
        (arguments["title"] as? String)?.takeIf { it.isNotBlank() }?.let {
            videoTitle = it
            editor.putString(MediaPlaybackService.KEY_LAST_TITLE, it)
        }
        (arguments["artist"] as? String)?.takeIf { it.isNotBlank() }?.let {
            editor.putString(MediaPlaybackService.KEY_LAST_ARTIST, it)
        }
        (arguments["positionMs"] as? Number)?.toLong()?.coerceAtLeast(0L)?.let {
            editor.putLong(MediaPlaybackService.KEY_LAST_POSITION_MS, it)
        }
        (arguments["playing"] as? Boolean)?.let {
            isPlaying = it
            editor.putBoolean(MediaPlaybackService.KEY_IS_PLAYING, it)
        }
        try {
            editor.apply()
        } catch (_: Exception) {
            // Playback state remains available in memory if persistence fails.
        }
    }

    private fun requestMediaNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            Log.d("BG_AUDIO", "POST_NOTIFICATIONS already granted")
            return
        }
        if (notificationPermissionRequested) return
        notificationPermissionRequested = true
        Log.d("BG_AUDIO", "requesting POST_NOTIFICATIONS permission")
        try {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST_CODE,
            )
        } catch (e: Exception) {
            Log.w("BG_AUDIO", "POST_NOTIFICATIONS request failed", e)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            Log.d("BG_AUDIO", "POST_NOTIFICATIONS result granted=$granted")
        }
    }

    private fun resumeWebViewVideoFallback() {
        val generation = ++mediaPlayFallbackGeneration
        attemptWebViewVideoFallback(generation, 0)
    }

    private fun cancelWebViewVideoFallback() {
        mediaPlayFallbackGeneration++
    }

    private fun attemptWebViewVideoFallback(generation: Int, attempt: Int) {
        if (generation != mediaPlayFallbackGeneration || isFinishing || isDestroyed) return
        val webView = window?.decorView?.let { findWebView(it) }
        if (webView == null) {
            if (attempt < 5) {
                mainHandler.postDelayed({ attemptWebViewVideoFallback(generation, attempt + 1) }, 500L)
            }
            return
        }
        try {
            webView.onResume()
            webView.resumeTimers()
            webView.evaluateJavascript(
                """(function(){try{var v=document.querySelector('video');if(!v)return false;var p=v.play();if(p&&p.catch)p.catch(function(){});return true;}catch(e){return false;}})()""",
            ) { result ->
                if (result != "true" && attempt < 5 &&
                    generation == mediaPlayFallbackGeneration && !isFinishing && !isDestroyed
                ) {
                    mainHandler.postDelayed({ attemptWebViewVideoFallback(generation, attempt + 1) }, 500L)
                }
            }
        } catch (_: Exception) {
            if (attempt < 5 && generation == mediaPlayFallbackGeneration) {
                mainHandler.postDelayed({ attemptWebViewVideoFallback(generation, attempt + 1) }, 500L)
            }
        }
    }

    private fun findWebView(view: View): WebView? {
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (index in 0 until view.childCount) {
                findWebView(view.getChildAt(index))?.let { return it }
            }
        }
        return null
    }

    private fun syncBackgroundPlaybackState() {
        val skipReason = when {
            !isPipAllowed -> "pipNotAllowed"
            isActivityInForeground -> "activityForeground"
            isInPipMode -> "inPip"
            isEnteringPip -> "enteringPip"
            isFinishing -> "finishing"
            isDestroyed -> "destroyed"
            else -> null
        }
        val shouldRunInBackground = skipReason == null

        if (shouldRunInBackground) {
            if (backgroundPlaybackServiceStarted) {
                Log.d("BG_AUDIO", "syncBackground update service")
                updateBackgroundPlaybackService()
            } else {
                Log.d("BG_AUDIO", "syncBackground start service")
                startBackgroundPlaybackService()
            }
        } else {
            Log.d(
                "BG_AUDIO",
                "syncBackground skip service reason=$skipReason " +
                    "started=$backgroundPlaybackServiceStarted playing=$isPlaying",
            )
            stopBackgroundPlaybackService()
        }
        setBackgroundVisibilityOverride(shouldRunInBackground && isPlaying)
    }

    private fun startBackgroundPlaybackServiceFromFlutter(): Boolean {
        val skipReason = when {
            isInPipMode -> "inPip"
            isEnteringPip -> "enteringPip"
            isFinishing -> "finishing"
            isDestroyed -> "destroyed"
            else -> null
        }
        if (skipReason != null) {
            Log.d(
                "BG_AUDIO",
                "Flutter start service skipped reason=$skipReason playing=$isPlaying",
            )
            return false
        }
        if (backgroundPlaybackServiceStarted) {
            // onPause() usually starts the service before Flutter reports
            // `paused`; don't issue a duplicate start from the background.
            val active = MediaPlaybackService.activeInstance
            if (active != null) {
                active.updateStatus(backgroundAudioStatus)
                updateBackgroundPlaybackService()
            }
            Log.d(
                "BG_AUDIO",
                "Flutter start service already requested active=${active != null} " +
                    "status=\"$backgroundAudioStatus\"",
            )
            return true
        }
        val started = startBackgroundPlaybackService()
        Log.d(
            "BG_AUDIO",
            "Flutter start service requested started=$started playing=$isPlaying " +
                "status=\"$backgroundAudioStatus\"",
        )
        return started
    }

    private fun pushBackgroundAudioStatus(status: String) {
        val active = MediaPlaybackService.activeInstance
        if (active != null) {
            try {
                Log.d("BG_AUDIO", "status -> active service \"$status\"")
                active.updateStatus(status)
            } catch (e: Exception) {
                Log.w("BG_AUDIO", "status update to active service failed", e)
            }
            return
        }
        if (backgroundPlaybackServiceStarted) {
            try {
                val intent = Intent(this, MediaPlaybackService::class.java)
                    .setAction(MediaPlaybackService.ACTION_UPDATE_STATUS)
                    .putExtra(MediaPlaybackService.EXTRA_STATUS, status)
                ContextCompat.startForegroundService(this, intent)
                Log.d("BG_AUDIO", "status queued via foreground service \"$status\"")
            } catch (e: Exception) {
                Log.w("BG_AUDIO", "status queue to service failed", e)
            }
            return
        }
        Log.d("BG_AUDIO", "status stored; service not started yet \"$status\"")
    }

    private fun backgroundPlaybackIntent(action: String): Intent {
        val prefs = getSharedPreferences(MediaPlaybackService.PREFS_NAME, Context.MODE_PRIVATE)
        return Intent(this, MediaPlaybackService::class.java)
            .setAction(action)
            .putExtra(MediaPlaybackService.EXTRA_PLAYING, isPlaying)
            .putExtra(MediaPlaybackService.EXTRA_VIDEO_ID, prefs.getString(
                MediaPlaybackService.KEY_LAST_VIDEO_ID,
                "",
            ))
            .putExtra(MediaPlaybackService.EXTRA_TITLE, prefs.getString(
                MediaPlaybackService.KEY_LAST_TITLE,
                videoTitle,
            ))
            .putExtra(MediaPlaybackService.EXTRA_ARTIST, prefs.getString(
                MediaPlaybackService.KEY_LAST_ARTIST,
                "Background Play",
            ))
            .putExtra(MediaPlaybackService.EXTRA_POSITION_MS, prefs.getLong(
                MediaPlaybackService.KEY_LAST_POSITION_MS,
                0L,
            ))
            .putExtra(MediaPlaybackService.EXTRA_STATUS, backgroundAudioStatus)
    }

    private fun startBackgroundPlaybackService(): Boolean {
        val serviceIntent = backgroundPlaybackIntent(MediaPlaybackService.ACTION_UPDATE_STATE)
        return try {
            ContextCompat.startForegroundService(this, serviceIntent)
            backgroundPlaybackServiceStarted = true
            Log.d(
                "BG_AUDIO",
                "ContextCompat.startForegroundService OK status=\"$backgroundAudioStatus\"",
            )
            true
        } catch (e: SecurityException) {
            Log.w("BG_AUDIO", "startForegroundService SecurityException", e)
            backgroundPlaybackServiceStarted =
                MediaPlaybackService.activeInstance != null
            false
        } catch (e: IllegalStateException) {
            // Menangkap ForegroundServiceStartNotAllowedException (Android 12+).
            Log.w("BG_AUDIO", "startForegroundService IllegalStateException", e)
            backgroundPlaybackServiceStarted =
                MediaPlaybackService.activeInstance != null
            false
        } catch (e: Exception) {
            // Service startup errors must not crash the Activity.
            Log.w("BG_AUDIO", "startForegroundService failed", e)
            backgroundPlaybackServiceStarted =
                MediaPlaybackService.activeInstance != null
            false
        }
    }

    private fun updateBackgroundPlaybackService(): Boolean {
        return try {
            ContextCompat.startForegroundService(
                this,
                backgroundPlaybackIntent(MediaPlaybackService.ACTION_UPDATE_STATE),
            )
            backgroundPlaybackServiceStarted = true
            Log.d("BG_AUDIO", "updateBackgroundPlaybackService OK")
            true
        } catch (e: SecurityException) {
            // Service update may be rejected by system policy.
            Log.w("BG_AUDIO", "updateBackgroundPlaybackService SecurityException", e)
            backgroundPlaybackServiceStarted =
                MediaPlaybackService.activeInstance != null
            false
        } catch (e: IllegalStateException) {
            // Service may already be stopping.
            Log.w("BG_AUDIO", "updateBackgroundPlaybackService IllegalStateException", e)
            backgroundPlaybackServiceStarted =
                MediaPlaybackService.activeInstance != null
            false
        } catch (e: Exception) {
            // Service may already be stopping.
            Log.w("BG_AUDIO", "updateBackgroundPlaybackService failed", e)
            backgroundPlaybackServiceStarted =
                MediaPlaybackService.activeInstance != null
            false
        }
    }

    private fun stopBackgroundPlaybackService() {
        try {
            stopService(Intent(this, MediaPlaybackService::class.java))
        } catch (_: Exception) {
            // Service mungkin sudah dihentikan sistem.
        }
        backgroundPlaybackServiceStarted = false
    }

    private fun setBackgroundVisibilityOverride(enabled: Boolean) {
        backgroundVisibilityOverride = enabled
        mainHandler.removeCallbacks(backgroundVisibilityRunnable)
        applyBackgroundVisibilityOverride(enabled)
        if (enabled) {
            mainHandler.postDelayed(
                backgroundVisibilityRunnable,
                BACKGROUND_VISIBILITY_INTERVAL_MS,
            )
        }
    }

    private fun applyBackgroundVisibilityOverride(enabled: Boolean) {
        val root = window?.decorView ?: return
        updateWebViewVisibility(root, enabled)
        root.post {
            if (!isFinishing && !isDestroyed && backgroundVisibilityOverride == enabled) {
                updateWebViewVisibility(root, enabled)
            }
        }
    }

    private fun updateWebViewVisibility(view: View, enabled: Boolean) {
        if (view is WebView) {
            try {
                if (enabled) {
                    view.onResume()
                    view.resumeTimers()
                }
                view.evaluateJavascript(backgroundVisibilityScript(enabled), null)
            } catch (_: Exception) {
                // WebView mungkin belum selesai dibuat atau sedang teardown.
            }
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                updateWebViewVisibility(view.getChildAt(i), enabled)
            }
        }
    }

    private fun backgroundVisibilityScript(enabled: Boolean): String = """
        (function () {
          const active = $enabled;
          window.__dplayerBackgroundPlayActive = active;
          if (!window.__dplayerVisibilityOverrideInstalled) {
            const hiddenDescriptor = Object.getOwnPropertyDescriptor(Document.prototype, 'hidden');
            const stateDescriptor = Object.getOwnPropertyDescriptor(Document.prototype, 'visibilityState');
            try {
              Object.defineProperty(document, 'hidden', {
                configurable: true,
                get: function () {
                  if (window.__dplayerBackgroundPlayActive) return false;
                  return hiddenDescriptor && hiddenDescriptor.get
                    ? hiddenDescriptor.get.call(this)
                    : false;
                }
              });
              Object.defineProperty(document, 'visibilityState', {
                configurable: true,
                get: function () {
                  if (window.__dplayerBackgroundPlayActive) return 'visible';
                  return stateDescriptor && stateDescriptor.get
                    ? stateDescriptor.get.call(this)
                    : 'visible';
                }
              });
              document.addEventListener('visibilitychange', function (event) {
                if (window.__dplayerBackgroundPlayActive) {
                  event.stopImmediatePropagation();
                }
              }, true);
              window.__dplayerVisibilityOverrideInstalled = true;
            } catch (_) {
              // Browser bisa menolak override property pada versi tertentu.
            }
          }
          if (!active) {
            try {
              delete document.hidden;
              delete document.visibilityState;
            } catch (_) {}
          }
        })();
    """.trimIndent()

    private fun buildPipParams(): PictureInPictureParams {
        val toggleIntent = Intent(ACTION_PIP_TOGGLE).setPackage(packageName)
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_IMMUTABLE
            } else {
                0
            })
        val pendingIntent = PendingIntent.getBroadcast(
            this,
            PIP_TOGGLE_REQUEST_CODE,
            toggleIntent,
            pendingFlags
        )
        val icon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val title = if (isPlaying) "Pause" else "Play"
        val description = if (isPlaying) "Jeda video" else "Putar video"
        val action = RemoteAction(
            Icon.createWithResource(this, icon),
            title,
            description,
            pendingIntent
        )
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
            .setActions(listOf(action))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Android 12+: auto-enter hanya saat player benar-benar sedang play.
            builder.setAutoEnterEnabled(isPipAllowed && isPlaying)
        }
        return builder.build()
    }

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        // Jangan masuk PiP saat activity sedang finishing/teardown atau
        // transisi PiP lain masih berjalan (mis. Back 2x beruntun).
        if (isFinishing || isDestroyed || isInPipMode || isEnteringPip) {
            return false
        }
        isEnteringPip = true
        Log.d("BG_AUDIO", "enterPip requested isEnteringPip=true")
        // Pastikan WebView tetap aktif saat transisi ke PiP.
        try {
            resumeWebViewPlayback()
        } catch (e: Exception) {
            // Abaikan error WebView saat transisi.
        }
        // Fallback: lepas kunci jika callback PiP tidak pernah datang.
        mainHandler.removeCallbacks(pipEnterFallbackRunnable)
        mainHandler.postDelayed(pipEnterFallbackRunnable, PIP_ENTER_FALLBACK_MS)
        return try {
            val entered = enterPictureInPictureMode(buildPipParams())
            if (!entered) clearEnteringPip("enterPip rejected")
            entered
        } catch (e: Exception) {
            clearEnteringPip("enterPip failed")
            false
        }
    }

    private fun updatePipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (isFinishing || isDestroyed) return
        try {
            setPictureInPictureParams(buildPipParams())
        } catch (e: Exception) {
            // Activity sudah keluar dari mode PiP / sedang transisi.
        }
    }

    private fun updatePipActions() {
        if (!isInPipMode) return
        updatePipParams()
    }

    /// WebView.pauseTimers() bersifat global per proses; pastikan tidak ada
    /// timer WebView yang tertinggal pause saat masuk/menjalankan PiP.
    private fun resumeWebViewPlayback() {
        val root = window?.decorView ?: return
        resumeWebViews(root)
        root.post { resumeWebViews(root) }
    }

    private fun resumeWebViews(view: View) {
        if (view is WebView) {
            try {
                view.onResume()
                view.resumeTimers()
            } catch (_: Exception) {
                // WebView belum siap atau sudah dilepas.
            }
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                resumeWebViews(view.getChildAt(i))
            }
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 12+ memakai setAutoEnterEnabled yang sudah disinkronkan
        // dengan state play/pause. Android 8-11 masuk PiP secara eksplisit.
        // Jangan mencoba masuk saat pause, atau saat PiP/transisi sudah berjalan.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            isPipAllowed && isPlaying && !isInPipMode && !isEnteringPip
        ) {
            enterPip()
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        isInPipMode = isInPictureInPictureMode
        // Selalu lepas kunci transisi, baik saat masuk maupun keluar PiP.
        clearEnteringPip("pipModeChanged=$isInPictureInPictureMode")
        syncBackgroundPlaybackState()
        if (isInPictureInPictureMode) {
            // Jangan jeda video di PiP: sentuhan ke WebView diblokir Android,
            // sehingga kontrol Play/Pause lewat RemoteAction native.
            try {
                resumeWebViewPlayback()
            } catch (e: Exception) {
                // Abaikan error WebView saat transisi.
            }
            updatePipActions()
        }
        // Beri tahu Flutter agar hanya pemutar video yang ditampilkan dan
        // playback tidak dijeda selama mode PiP.
        try {
            pipChannel?.invokeMethod("pipModeChanged", isInPictureInPictureMode)
        } catch (e: Exception) {
            // Channel Flutter belum siap / sudah ditutup.
        }
    }

    override fun onPause() {
        // Start the foreground service before super.onPause() drops the app's
        // foreground status, avoiding Android's background-start restriction.
        isActivityInForeground = false
        Log.d(
            "BG_AUDIO",
            "onPause isPlaying=$isPlaying isPip=$isInPipMode isEnteringPip=$isEnteringPip",
        )
        syncBackgroundPlaybackState()
        super.onPause()
        // WebView dapat menjeda media saat Activity masuk background, bahkan
        // tanpa PiP. Pertahankan audio/video untuk PiP atau bila layanan audio
        // native tidak aktif; saat native background audio aktif biarkan
        // WebView benar-benar pause agar tidak merebut audio focus.
        if (isInPipMode || isEnteringPip ||
            (isPlaying && !backgroundPlaybackServiceStarted)
        ) {
            try {
                resumeWebViewPlayback()
            } catch (e: Exception) {
                // Abaikan error WebView saat transisi/background.
            }
        }
    }

    override fun onStop() {
        super.onStop()
        // Pressing Home without entering PiP reports onStop; never leave the
        // PiP transition flag stuck true in that case.
        if (!isInPipMode) {
            clearEnteringPip("onStopWithoutPip")
        }
    }

    override fun onResume() {
        super.onResume()
        isActivityInForeground = true
        syncBackgroundPlaybackState()
        if (!isInPipMode) clearEnteringPip("onResume")
        if (isInPipMode) {
            try {
                resumeWebViewPlayback()
            } catch (e: Exception) {
                // Abaikan error WebView saat transisi.
            }
        }
    }
}

package com.trexz.youtube_player_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log

class MediaPlaybackService : Service() {
    companion object {
        @Volatile
        var activeInstance: MediaPlaybackService? = null
        private const val CHANNEL_ID = "dplayer_media_playback"
        private const val CHANNEL_NAME = "Pemutaran media"
        private const val NOTIFICATION_ID = 1101
        private const val REQUEST_PLAY_PAUSE = 1102
        private const val REQUEST_PREVIOUS = 1103
        private const val REQUEST_NEXT = 1104
        private const val REQUEST_STOP = 1105

        const val ACTION_UPDATE_STATE = "com.trexz.youtube_player_app.MEDIA_UPDATE_STATE"
        const val ACTION_PLAY = "com.trexz.youtube_player_app.MEDIA_PLAY"
        const val ACTION_PAUSE = "com.trexz.youtube_player_app.MEDIA_PAUSE"
        const val ACTION_NEXT = "com.trexz.youtube_player_app.MEDIA_NEXT"
        const val ACTION_PREVIOUS = "com.trexz.youtube_player_app.MEDIA_PREVIOUS"
        const val ACTION_TOGGLE_PLAYBACK = "com.trexz.youtube_player_app.MEDIA_TOGGLE_PLAYBACK"
        const val ACTION_STOP_PLAYBACK = "com.trexz.youtube_player_app.MEDIA_STOP_PLAYBACK"
        const val ACTION_UPDATE_STATUS = "com.trexz.youtube_player_app.MEDIA_UPDATE_STATUS"

        const val EXTRA_PLAYING = "playing"
        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_VIDEO_ID = "videoId"
        const val EXTRA_POSITION_MS = "positionMs"
        const val EXTRA_STATUS = "status"

        const val PREFS_NAME = "dplayer_media_playback"
        const val KEY_LAST_VIDEO_ID = "lastVideoId"
        const val KEY_LAST_TITLE = "lastTitle"
        const val KEY_LAST_ARTIST = "lastArtist"
        const val KEY_LAST_POSITION_MS = "lastPositionMs"
        const val KEY_IS_PLAYING = "isPlaying"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        if (focusChange == AudioManager.AUDIOFOCUS_LOSS ||
            focusChange == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
        ) {
            mainHandler.post {
                if (!serviceDestroyed) handlePause()
            }
        }
    }
    private var mediaSession: MediaSession? = null
    private var isPlaying = false
    private var dartConfirmedPlaying = false
    private var playbackError = ""
    private var videoId = ""
    private var title = "dPlayer"
    private var artist = "Background Play"
    private var positionMs = 0L
    private var statusText = ""
    private var isForeground = false
    private var serviceDestroyed = false

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        try {
            createNotificationChannel()
        } catch (_: Exception) {
            // Notification channel failure must not crash the app process.
        }
        // Android only gives a foreground service ~5 seconds to post its
        // notification. Enter the foreground immediately at the top of
        // onCreate with a safe placeholder status; onStartCommand refreshes it
        // from EXTRA_STATUS/metadata synchronously before doing any work.
        if (statusText.isBlank()) statusText = "BG: Starting..."
        val foregroundStarted = startAsForeground()
        Log.d(
            "BG_AUDIO",
            "onCreate startForeground=$foregroundStarted status=\"$statusText\"",
        )
        loadLastPlaybackState()
        try {
            createMediaSession()
        } catch (_: Exception) {
            try {
                mediaSession?.release()
            } catch (_: Exception) {
                // Ignore partial MediaSession initialization failure.
            }
            mediaSession = null
        }
    }

    private fun createMediaSession() {
        mediaSession = MediaSession(this, "dPlayer").apply {
            setFlags(
                MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS,
            )
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    Log.d("BG_AUDIO", "MediaSession onPlay")
                    handlePlay()
                }

                override fun onPause() {
                    Log.d("BG_AUDIO", "MediaSession onPause")
                    handlePause()
                }

                override fun onStop() {
                    Log.d("BG_AUDIO", "MediaSession onStop")
                    handleStop()
                }

                override fun onSkipToNext() = sendMediaCommand("next")
                override fun onSkipToPrevious() = sendMediaCommand("previous")
            }, mainHandler)
            isActive = true
        }
        updateMediaSession()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Read extras synchronously and call startForeground() at the very top
        // of onStartCommand so Android's 5-second foreground-service deadline
        // is always met, regardless of the action being processed.
        applyIntentExtras(intent)
        if (statusText.isBlank()) statusText = "BG: Starting..."
        val foregroundStarted = startAsForeground()
        Log.d(
            "BG_AUDIO",
            "onStartCommand action=${intent?.action} startForeground=$foregroundStarted " +
                "status=\"$statusText\"",
        )
        persistPlaybackState()

        when (intent?.action) {
            ACTION_PLAY -> {
                Log.d("BG_AUDIO", "onStartCommand ACTION_PLAY")
                handlePlay()
                return START_NOT_STICKY
            }
            ACTION_PAUSE -> {
                Log.d("BG_AUDIO", "onStartCommand ACTION_PAUSE")
                handlePause()
                return START_NOT_STICKY
            }
            ACTION_NEXT -> {
                sendMediaCommand("next")
                return START_NOT_STICKY
            }
            ACTION_PREVIOUS -> {
                sendMediaCommand("previous")
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_PLAYBACK -> {
                if (isPlaying) handlePause() else handlePlay()
                return START_NOT_STICKY
            }
            ACTION_STOP_PLAYBACK -> {
                handleStop()
                stopSelf(startId)
                return START_NOT_STICKY
            }
            ACTION_UPDATE_STATE -> {
                updateMediaSession()
                if (isForeground) {
                    updateForegroundNotification()
                } else if (!startAsForeground()) {
                    Log.w("BG_AUDIO", "ACTION_UPDATE_STATE cannot enter foreground")
                    releaseWakeLock()
                    abandonAudioFocus()
                    stopSelf(startId)
                    return START_NOT_STICKY
                }
                updateWakeLock()
                updateAudioFocus()
                return START_NOT_STICKY
            }
            ACTION_UPDATE_STATUS -> {
                // Keep the service alive even for errors; the notification
                // stays visible with the error/status for debugging.
                updateStatus(intent.getStringExtra(EXTRA_STATUS).orEmpty())
                return START_NOT_STICKY
            }
        }

        updateMediaSession()
        if (!isForeground && !startAsForeground()) {
            Log.w("BG_AUDIO", "onStartCommand cannot enter foreground")
            releaseWakeLock()
            abandonAudioFocus()
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (isForeground) updateForegroundNotification()
        updateWakeLock()
        updateAudioFocus()
        return START_NOT_STICKY
    }

    private fun loadLastPlaybackState() {
        try {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            videoId = prefs.getString(KEY_LAST_VIDEO_ID, videoId).orEmpty()
            title = prefs.getString(KEY_LAST_TITLE, title).orEmpty().ifBlank { "dPlayer" }
            artist = prefs.getString(KEY_LAST_ARTIST, artist).orEmpty().ifBlank { "Background Play" }
            positionMs = prefs.getLong(KEY_LAST_POSITION_MS, positionMs).coerceAtLeast(0L)
            isPlaying = prefs.getBoolean(KEY_IS_PLAYING, isPlaying)
        } catch (_: Exception) {
            // Playback can continue with in-memory defaults if storage is unavailable.
        }
    }

    private fun applyIntentExtras(intent: Intent?) {
        if (intent == null) return
        if (intent.hasExtra(EXTRA_PLAYING)) {
            val playing = intent.getBooleanExtra(EXTRA_PLAYING, false)
            isPlaying = playing
            playbackError = ""
            if (!playing) dartConfirmedPlaying = false
        }
        intent.getStringExtra(EXTRA_VIDEO_ID)?.takeIf { it.isNotBlank() }?.let { videoId = it }
        intent.getStringExtra(EXTRA_TITLE)?.trim()?.takeIf { it.isNotBlank() }?.let { title = it }
        intent.getStringExtra(EXTRA_ARTIST)?.trim()?.takeIf { it.isNotBlank() }?.let { artist = it }
        if (intent.hasExtra(EXTRA_POSITION_MS)) {
            positionMs = intent.getLongExtra(EXTRA_POSITION_MS, positionMs).coerceAtLeast(0L)
        }
        if (intent.hasExtra(EXTRA_STATUS)) {
            statusText = intent.getStringExtra(EXTRA_STATUS).orEmpty().trim().take(120)
        }
    }

    private fun persistPlaybackState() {
        try {
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_LAST_VIDEO_ID, videoId)
                .putString(KEY_LAST_TITLE, title)
                .putString(KEY_LAST_ARTIST, artist)
                .putLong(KEY_LAST_POSITION_MS, positionMs)
                .putBoolean(KEY_IS_PLAYING, isPlaying)
                .apply()
        } catch (_: Exception) {
            // Persistence failure must not stop playback.
        }
    }

    private fun handlePlay() {
        loadLastPlaybackState()
        isPlaying = true
        dartConfirmedPlaying = false
        playbackError = ""
        persistPlaybackState()
        if (!isForeground) {
            if (!startAsForeground()) {
                isPlaying = false
                dartConfirmedPlaying = false
                persistPlaybackState()
                releaseWakeLock()
                abandonAudioFocus()
                stopSelf()
                return
            }
            isForeground = true
        }
        // Request audio focus BEFORE asking Dart to start. The media session
        // remains STATE_BUFFERING until Dart reports actual just_audio playing.
        requestAudioFocus()
        updateMediaSession()
        updateForegroundNotification()
        updateWakeLock()
        Log.d(
            "BG_AUDIO",
            "handlePlay dispatch remotePlay videoId=$videoId positionMs=$positionMs " +
                "audioFocus=$hasAudioFocus",
        )
        sendMediaCommand("play")
    }

    private fun handlePause() {
        isPlaying = false
        dartConfirmedPlaying = false
        playbackError = ""
        refreshPositionFromPrefs()
        persistPlaybackState()
        updateMediaSession()
        if (isForeground) updateForegroundNotification()
        updateWakeLock()
        updateAudioFocus()
        sendMediaCommand("pause")
    }

    private fun handleStop() {
        isPlaying = false
        dartConfirmedPlaying = false
        playbackError = ""
        refreshPositionFromPrefs()
        persistPlaybackState()
        updateMediaSession()
        if (isForeground) updateForegroundNotification()
        updateWakeLock()
        updateAudioFocus()
        sendMediaCommand("stop")
    }

    /// Called from Dart after just_audio reports its actual player state.
    /// STATE_PLAYING is only published after actual playback has started.
    fun updateDartPlaybackState(
        playing: Boolean,
        reportedPositionMs: Long? = null,
        error: String? = null,
    ) {
        if (serviceDestroyed) return
        if (reportedPositionMs != null) {
            positionMs = reportedPositionMs.coerceAtLeast(0L)
        }
        val errorText = error?.trim().orEmpty().take(120)
        if (playing) {
            dartConfirmedPlaying = true
            isPlaying = true
            playbackError = ""
        } else {
            dartConfirmedPlaying = false
            if (errorText.isNotEmpty()) {
                isPlaying = false
                playbackError = errorText
            }
        }
        Log.d(
            "BG_AUDIO",
            "Dart playback state playing=$playing confirmed=$dartConfirmedPlaying " +
                "error=\"$errorText\" positionMs=$positionMs state=${currentPlaybackState()}",
        )
        persistPlaybackState()
        updateMediaSession()
        if (isForeground) updateForegroundNotification()
        updateWakeLock()
        updateAudioFocus()
    }

    fun updatePosition(newPositionMs: Long) {
        if (serviceDestroyed) return
        positionMs = newPositionMs.coerceAtLeast(0L)
        if (isPlaying && dartConfirmedPlaying) updateMediaSession()
    }

    private fun currentPlaybackState(): Int = when {
        isPlaying && dartConfirmedPlaying -> PlaybackState.STATE_PLAYING
        isPlaying -> PlaybackState.STATE_BUFFERING
        playbackError.isNotBlank() -> PlaybackState.STATE_ERROR
        else -> PlaybackState.STATE_PAUSED
    }

    /// Native background audio mirrors its progress into SharedPreferences.
    /// Read it before persisting pause/stop so the in-memory position does not
    /// overwrite the fresher position with the value from service start.
    private fun refreshPositionFromPrefs() {
        try {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (prefs.contains(KEY_LAST_POSITION_MS)) {
                positionMs = prefs.getLong(KEY_LAST_POSITION_MS, positionMs)
                    .coerceAtLeast(0L)
            }
        } catch (_: Exception) {
            // Keep in-memory position if prefs are unavailable.
        }
    }

    /// Updates the notification subtitle with a short background-audio status
    /// or error (e.g. "BG: Resolving..." / "BG Error: 403").
    fun updateStatus(status: String) {
        if (serviceDestroyed) return
        statusText = status.trim().take(120)
        Log.d("BG_AUDIO", "notification status=\"$statusText\"")
        try {
            if (isForeground) {
                updateForegroundNotification()
            } else {
                // Never drop a status/error update just because startForeground
                // has not run yet on this service instance.
                startAsForeground()
            }
        } catch (_: Exception) {
            // Status update failure must not crash playback.
        }
    }

    private fun updateMediaSession() {
        val session = mediaSession ?: return
        try {
            session.isActive = true
            session.setMetadata(
                MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                    .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
                    .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, artist)
                    .build(),
            )

            val actions = PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_STOP or
                PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                PlaybackState.ACTION_SKIP_TO_NEXT
            val state = currentPlaybackState()
            val stateBuilder = PlaybackState.Builder()
                .setActions(actions)
                .setState(
                    state,
                    positionMs,
                    if (state == PlaybackState.STATE_PLAYING) 1f else 0f,
                )
            if (playbackError.isNotBlank()) {
                stateBuilder.setErrorMessage(playbackError)
            }
            session.setPlaybackState(stateBuilder.build())
        } catch (_: Exception) {
            // Session may already have been released while an update was queued.
        }
    }

    private fun sendMediaCommand(command: String) {
        val dispatch = Runnable {
            if (serviceDestroyed) return@Runnable
            try {
                val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                applicationContext.sendBroadcast(
                    Intent(MainActivity.ACTION_MEDIA_SESSION_COMMAND)
                        .setPackage(packageName)
                        .putExtra(MainActivity.EXTRA_MEDIA_COMMAND, command)
                        .putExtra(KEY_LAST_VIDEO_ID, prefs.getString(KEY_LAST_VIDEO_ID, videoId))
                        .putExtra(KEY_LAST_TITLE, prefs.getString(KEY_LAST_TITLE, title))
                        .putExtra(KEY_LAST_ARTIST, prefs.getString(KEY_LAST_ARTIST, artist))
                        .putExtra(KEY_LAST_POSITION_MS, prefs.getLong(KEY_LAST_POSITION_MS, positionMs)),
                )
            } catch (_: Exception) {
                // Activity/receiver mungkin sudah tidak aktif saat callback datang.
            }
        }
        try {
            if (Looper.myLooper() == Looper.getMainLooper()) dispatch.run()
            else mainHandler.post(dispatch)
        } catch (_: Exception) {
            // Main looper/service may be tearing down.
        }
    }

    private fun startAsForeground(): Boolean {
        if (serviceDestroyed) return false
        return try {
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            isForeground = true
            true
        } catch (e: SecurityException) {
            // Izin atau deklarasi service mungkin tidak tersedia pada perangkat.
            Log.w("BG_AUDIO", "startForeground SecurityException", e)
            false
        } catch (e: IllegalStateException) {
            // Termasuk ForegroundServiceStartNotAllowedException di Android 12+.
            Log.w("BG_AUDIO", "startForeground IllegalStateException", e)
            false
        } catch (e: Exception) {
            // Hindari crash jika notification atau foreground start gagal.
            Log.w("BG_AUDIO", "startForeground failed", e)
            false
        }
    }

    private fun updateForegroundNotification() {
        try {
            val notification = buildNotification()
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(NOTIFICATION_ID, notification)
        } catch (_: Exception) {
            // Notification update failure should not take down playback.
        }
    }

    private fun createOpenAppPendingIntent(): PendingIntent {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            pendingIntentFlags(),
        )
    }

    private fun buildNotification(): Notification {
        val openAppPendingIntent = createOpenAppPendingIntent()
        val playPausePendingIntent = servicePendingIntent(
            if (isPlaying) ACTION_PAUSE else ACTION_PLAY,
            REQUEST_PLAY_PAUSE,
        )
        val previousPendingIntent = servicePendingIntent(ACTION_PREVIOUS, REQUEST_PREVIOUS)
        val nextPendingIntent = servicePendingIntent(ACTION_NEXT, REQUEST_NEXT)
        val stopPendingIntent = servicePendingIntent(ACTION_STOP_PLAYBACK, REQUEST_STOP)
        val playPauseIcon = if (isPlaying) {
            android.R.drawable.ic_media_pause
        } else {
            android.R.drawable.ic_media_play
        }
        val playPauseLabel = if (isPlaying) "Pause" else "Play"
        val sessionToken = mediaSession?.sessionToken

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        val contentText = if (statusText.isNotBlank()) statusText else artist
        builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText(contentText)
            .setSubText(if (statusText.isNotBlank()) statusText else null)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openAppPendingIntent)
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, playPauseIcon),
                    playPauseLabel,
                    playPausePendingIntent,
                ).build(),
            )
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_previous),
                    "Previous",
                    previousPendingIntent,
                ).build(),
            )
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_media_next),
                    "Next",
                    nextPendingIntent,
                ).build(),
            )
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
                    "Stop",
                    stopPendingIntent,
                ).build(),
            )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP && sessionToken != null) {
            builder.setStyle(
                Notification.MediaStyle()
                    .setMediaSession(sessionToken)
                    .setShowActionsInCompactView(0, 1, 2),
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Show the media notification immediately instead of Android 12+'s
            // default 10-second foreground-service notification delay.
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            builder.setPriority(Notification.PRIORITY_LOW)
        }
        return builder.build()
    }

    private fun servicePendingIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, MediaPlaybackService::class.java).setAction(action)
        return PendingIntent.getService(this, requestCode, intent, pendingIntentFlags())
    }

    private fun pendingIntentFlags(): Int = PendingIntent.FLAG_UPDATE_CURRENT or
        (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_IMMUTABLE
        } else {
            0
        })

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Menjaga pemutaran media dPlayer saat aplikasi di latar belakang"
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(channel)
    }

    private fun updateWakeLock() {
        if (isPlaying) {
            acquireWakeLock()
        } else {
            releaseWakeLock()
        }
    }

    private fun updateAudioFocus() {
        if (isPlaying) {
            requestAudioFocus()
        } else {
            abandonAudioFocus()
        }
    }

    private fun requestAudioFocus() {
        if (hasAudioFocus) return
        try {
            val manager = audioManager
                ?: (getSystemService(Context.AUDIO_SERVICE) as AudioManager).also {
                    audioManager = it
                }
            val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
                val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attributes)
                    .setWillPauseWhenDucked(false)
                    .setOnAudioFocusChangeListener(audioFocusListener, mainHandler)
                    .build()
                audioFocusRequest = request
                manager.requestAudioFocus(request)
            } else {
                @Suppress("DEPRECATION")
                manager.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN,
                )
            }
            hasAudioFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            Log.d("BG_AUDIO", "requestAudioFocus result=$result granted=$hasAudioFocus")
        } catch (e: SecurityException) {
            Log.w("BG_AUDIO", "requestAudioFocus SecurityException", e)
            hasAudioFocus = false
        } catch (e: Exception) {
            // Audio focus failure must not crash the media service.
            Log.w("BG_AUDIO", "requestAudioFocus failed", e)
            hasAudioFocus = false
        }
    }

    private fun abandonAudioFocus() {
        if (!hasAudioFocus && audioFocusRequest == null) return
        Log.d("BG_AUDIO", "abandonAudioFocus")
        try {
            audioManager?.let { manager ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    audioFocusRequest?.let { manager.abandonAudioFocusRequest(it) }
                } else {
                    @Suppress("DEPRECATION")
                    manager.abandonAudioFocus(audioFocusListener)
                }
            }
        } catch (_: Exception) {
            // Focus may already have been released by the system.
        } finally {
            hasAudioFocus = false
            audioFocusRequest = null
        }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock?.isHeld == true) return
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "$packageName:MediaPlayback",
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
            Log.d("BG_AUDIO", "acquireWakeLock held=${wakeLock?.isHeld == true}")
        } catch (e: SecurityException) {
            Log.w("BG_AUDIO", "acquireWakeLock SecurityException", e)
            wakeLock = null
        } catch (e: Exception) {
            // WakeLock failure should not crash the media service.
            Log.w("BG_AUDIO", "acquireWakeLock failed", e)
            wakeLock = null
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { lock ->
                if (lock.isHeld) {
                    lock.release()
                    Log.d("BG_AUDIO", "releaseWakeLock")
                }
            }
        } catch (_: Exception) {
            // The lock can already have been released by the system.
        } finally {
            wakeLock = null
        }
    }

    override fun onDestroy() {
        serviceDestroyed = true
        if (activeInstance === this) activeInstance = null
        mainHandler.removeCallbacksAndMessages(null)
        releaseWakeLock()
        abandonAudioFocus()
        try {
            mediaSession?.run {
                setCallback(null)
                isActive = false
                release()
            }
        } catch (_: Exception) {
            // Session may already have been released.
        }
        mediaSession = null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
            // Foreground state may already have been cleared by Android.
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

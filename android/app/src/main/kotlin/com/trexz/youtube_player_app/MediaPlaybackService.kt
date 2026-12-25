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
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager

class MediaPlaybackService : Service() {
    companion object {
        private const val CHANNEL_ID = "dplayer_media_playback"
        private const val CHANNEL_NAME = "Pemutaran media"
        private const val NOTIFICATION_ID = 1101
        private const val REQUEST_PLAY_PAUSE = 1102
        private const val REQUEST_STOP = 1103

        const val ACTION_UPDATE_STATE = "com.trexz.youtube_player_app.MEDIA_UPDATE_STATE"
        const val ACTION_TOGGLE_PLAYBACK = "com.trexz.youtube_player_app.MEDIA_TOGGLE_PLAYBACK"
        const val ACTION_STOP_PLAYBACK = "com.trexz.youtube_player_app.MEDIA_STOP_PLAYBACK"

        const val EXTRA_PLAYING = "playing"
        const val EXTRA_TITLE = "title"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var mediaSession: MediaSession? = null
    private var isPlaying = false
    private var title = "dPlayer"
    private var isForeground = false
    private var serviceDestroyed = false

    override fun onCreate() {
        super.onCreate()
        try {
            createNotificationChannel()
        } catch (_: Exception) {
            // Notification channel failure must not crash the app process.
        }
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
                override fun onPlay() = sendMediaCommand("play")
                override fun onPause() = sendMediaCommand("pause")
                override fun onStop() = sendMediaCommand("stop")
                override fun onSkipToNext() = sendMediaCommand("next")
                override fun onSkipToPrevious() = sendMediaCommand("previous")
            }, mainHandler)
            setSessionActivity(createOpenAppPendingIntent())
            isActive = true
        }
        updateMediaSession()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_TOGGLE_PLAYBACK -> {
                try {
                    if (isPlaying) mediaSession?.controller?.transportControls?.pause()
                    else mediaSession?.controller?.transportControls?.play()
                } catch (_: Exception) {
                    // Session bisa sedang dihentikan ketika PendingIntent diproses.
                }
                return START_NOT_STICKY
            }
            ACTION_STOP_PLAYBACK -> {
                sendMediaCommand("stop")
                stopSelf(startId)
                return START_NOT_STICKY
            }
            ACTION_UPDATE_STATE -> {
                updateFromIntent(intent)
                updateMediaSession()
                if (isForeground) {
                    updateForegroundNotification()
                } else if (startAsForeground()) {
                    isForeground = true
                } else {
                    releaseWakeLock()
                    stopSelf(startId)
                    return START_NOT_STICKY
                }
                updateWakeLock()
                return START_NOT_STICKY
            }
        }

        updateFromIntent(intent)
        updateMediaSession()
        if (!startAsForeground()) {
            releaseWakeLock()
            stopSelf(startId)
            return START_NOT_STICKY
        }
        isForeground = true
        updateWakeLock()
        return START_NOT_STICKY
    }

    private fun updateFromIntent(intent: Intent?) {
        if (intent?.hasExtra(EXTRA_PLAYING) == true) {
            isPlaying = intent.getBooleanExtra(EXTRA_PLAYING, false)
        }
        val incomingTitle = intent?.getStringExtra(EXTRA_TITLE)?.trim()
        if (!incomingTitle.isNullOrEmpty()) title = incomingTitle
    }

    private fun updateMediaSession() {
        val session = mediaSession ?: return
        try {
            session.isActive = true
            session.setMetadata(
                MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                    .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, title)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, "Background Play")
                    .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, "Background Play")
                    .build(),
            )

            val actions = PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_STOP or
                PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                PlaybackState.ACTION_SKIP_TO_NEXT
            val state = if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
            session.setPlaybackState(
                PlaybackState.Builder()
                    .setActions(actions)
                    .setState(
                        state,
                        PlaybackState.PLAYBACK_POSITION_UNKNOWN,
                        if (isPlaying) 1f else 0f,
                    )
                    .build(),
            )
        } catch (_: Exception) {
            // Session may already have been released while an update was queued.
        }
    }

    private fun sendMediaCommand(command: String) {
        val dispatch = Runnable {
            if (serviceDestroyed) return@Runnable
            try {
                applicationContext.sendBroadcast(
                    Intent(MainActivity.ACTION_MEDIA_SESSION_COMMAND)
                        .setPackage(packageName)
                        .putExtra(MainActivity.EXTRA_MEDIA_COMMAND, command),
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
            true
        } catch (_: SecurityException) {
            // Izin atau deklarasi service mungkin tidak tersedia pada perangkat.
            false
        } catch (_: IllegalStateException) {
            // Termasuk ForegroundServiceStartNotAllowedException di Android 12+.
            false
        } catch (_: Exception) {
            // Hindari crash jika notification atau foreground start gagal.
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
        val togglePendingIntent = servicePendingIntent(
            ACTION_TOGGLE_PLAYBACK,
            REQUEST_PLAY_PAUSE,
        )
        val stopPendingIntent = servicePendingIntent(
            ACTION_STOP_PLAYBACK,
            REQUEST_STOP,
        )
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
        builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText("Background Play")
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openAppPendingIntent)
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, playPauseIcon),
                    playPauseLabel,
                    togglePendingIntent,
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
                    .setShowActionsInCompactView(0),
            )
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
        } catch (_: SecurityException) {
            wakeLock = null
        } catch (_: Exception) {
            // WakeLock failure should not crash the media service.
            wakeLock = null
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { lock ->
                if (lock.isHeld) lock.release()
            }
        } catch (_: Exception) {
            // The lock can already have been released by the system.
        } finally {
            wakeLock = null
        }
    }

    override fun onDestroy() {
        serviceDestroyed = true
        mainHandler.removeCallbacksAndMessages(null)
        releaseWakeLock()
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

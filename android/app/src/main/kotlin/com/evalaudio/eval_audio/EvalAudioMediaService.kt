package com.evalaudio.eval_audio

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import java.io.File

/**
 * Native Android Foreground Media Service for EvalAudio.
 *
 * Keeps libmpv playback alive when screen is off or app is backgrounded,
 * exposes Lock Screen / Quick Settings / Bluetooth AVRCP controls via
 * Android [MediaSession], manages Audio Focus ducking, and auto-pauses
 * on headphone disconnect (`ACTION_AUDIO_BECOMING_NOISY`).
 */
class EvalAudioMediaService : Service() {

    companion object {
        const val CHANNEL_ID = "evalaudio_playback_channel"
        const val NOTIFICATION_ID = 7071

        const val ACTION_UPDATE_STATE = "com.evalaudio.eval_audio.UPDATE_STATE"
        const val ACTION_PLAY = "com.evalaudio.eval_audio.PLAY"
        const val ACTION_PAUSE = "com.evalaudio.eval_audio.PAUSE"
        const val ACTION_NEXT = "com.evalaudio.eval_audio.NEXT"
        const val ACTION_PREVIOUS = "com.evalaudio.eval_audio.PREVIOUS"
        const val ACTION_STOP = "com.evalaudio.eval_audio.STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_ALBUM = "album"
        const val EXTRA_COVER_PATH = "coverPath"
        const val EXTRA_IS_PLAYING = "isPlaying"
        const val EXTRA_POSITION_MS = "positionMs"
        const val EXTRA_DURATION_MS = "durationMs"
        const val EXTRA_PLAYBACK_RATE = "playbackRate"

        @Volatile
        var actionDispatcher: ((action: String, value: Any?) -> Unit)? = null
    }

    private var mediaSession: MediaSession? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var audioManager: AudioManager? = null
    private var focusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private var noisyReceiverRegistered = false

    private var lastCoverPath: String? = null
    private var cachedCoverBitmap: Bitmap? = null

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                actionDispatcher?.invoke("pause", null)
            }
        }
    }

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasAudioFocus = false
                actionDispatcher?.invoke("pause", null)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                actionDispatcher?.invoke("duck", true)
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasAudioFocus = true
                actionDispatcher?.invoke("duck", false)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        createNotificationChannel()
        initMediaSession()
        initWakeLock()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "EvalAudio Playback",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Background lossless audio playback controls"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }
    }

    private fun initMediaSession() {
        mediaSession = MediaSession(this, "EvalAudioMediaSession").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    actionDispatcher?.invoke("play", null)
                }

                override fun onPause() {
                    actionDispatcher?.invoke("pause", null)
                }

                override fun onSkipToNext() {
                    actionDispatcher?.invoke("next", null)
                }

                override fun onSkipToPrevious() {
                    actionDispatcher?.invoke("previous", null)
                }

                override fun onSeekTo(pos: Long) {
                    actionDispatcher?.invoke("seek", pos)
                }

                override fun onStop() {
                    actionDispatcher?.invoke("stop", null)
                    stopForegroundAndSelf()
                }
            })
            isActive = true
        }
    }

    private fun initWakeLock() {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "EvalAudio::PlaybackWakeLock"
        ).apply {
            setReferenceCounted(false)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PLAY -> actionDispatcher?.invoke("play", null)
            ACTION_PAUSE -> actionDispatcher?.invoke("pause", null)
            ACTION_NEXT -> actionDispatcher?.invoke("next", null)
            ACTION_PREVIOUS -> actionDispatcher?.invoke("previous", null)
            ACTION_STOP -> {
                actionDispatcher?.invoke("stop", null)
                stopForegroundAndSelf()
            }
            ACTION_UPDATE_STATE -> handleStateUpdate(intent)
        }
        return START_NOT_STICKY
    }

    private fun handleStateUpdate(intent: Intent) {
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "EvalAudio"
        val artist = intent.getStringExtra(EXTRA_ARTIST) ?: "Lossless Audio"
        val album = intent.getStringExtra(EXTRA_ALBUM) ?: ""
        val coverPath = intent.getStringExtra(EXTRA_COVER_PATH)
        val isPlaying = intent.getBooleanExtra(EXTRA_IS_PLAYING, false)
        val positionMs = intent.getLongExtra(EXTRA_POSITION_MS, 0L)
        val durationMs = intent.getLongExtra(EXTRA_DURATION_MS, 0L)
        val playbackRate = intent.getFloatExtra(EXTRA_PLAYBACK_RATE, 1.0f)

        val coverBitmap = loadCoverBitmap(coverPath)

        if (isPlaying) {
            requestAudioFocusIfNeeded()
            registerNoisyReceiver()
            acquireWakeLock()
        } else {
            unregisterNoisyReceiver()
            releaseWakeLock()
        }

        val metadataBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
        if (coverBitmap != null) {
            metadataBuilder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, coverBitmap)
        }
        mediaSession?.setMetadata(metadataBuilder.build())

        val supportedActions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS or
            PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_STOP

        val playbackState = PlaybackState.Builder()
            .setActions(supportedActions)
            .setState(
                if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                positionMs,
                if (isPlaying) playbackRate else 0f
            )
            .build()
        mediaSession?.setPlaybackState(playbackState)

        val notification = buildNotification(
            title = title,
            artist = artist,
            album = album,
            coverBitmap = coverBitmap,
            isPlaying = isPlaying
        )

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(
        title: String,
        artist: String,
        album: String,
        coverBitmap: Bitmap?,
        isPlaying: Boolean
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val prevAction = Notification.Action.Builder(
            android.R.drawable.ic_media_previous,
            "Previous",
            servicePendingIntent(ACTION_PREVIOUS, 101)
        ).build()

        val playPauseAction = Notification.Action.Builder(
            if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
            if (isPlaying) "Pause" else "Play",
            servicePendingIntent(if (isPlaying) ACTION_PAUSE else ACTION_PLAY, 102)
        ).build()

        val nextAction = Notification.Action.Builder(
            android.R.drawable.ic_media_next,
            "Next",
            servicePendingIntent(ACTION_NEXT, 103)
        ).build()

        val mediaStyle = Notification.MediaStyle()
            .setMediaSession(mediaSession?.sessionToken)
            .setShowActionsInCompactView(0, 1, 2)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText(artist)
            .setSubText(album.ifBlank { null })
            .setContentIntent(contentIntent)
            .setDeleteIntent(servicePendingIntent(ACTION_STOP, 104))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(isPlaying)
            .setOnlyAlertOnce(true)
            .addAction(prevAction)
            .addAction(playPauseAction)
            .addAction(nextAction)
            .setStyle(mediaStyle)

        if (coverBitmap != null) {
            builder.setLargeIcon(coverBitmap)
        }
        return builder.build()
    }

    private fun servicePendingIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, EvalAudioMediaService::class.java).apply {
            this.action = action
        }
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun loadCoverBitmap(coverPath: String?): Bitmap? {
        if (coverPath.isNullOrBlank()) {
            lastCoverPath = null
            cachedCoverBitmap = null
            return null
        }
        if (coverPath == lastCoverPath && cachedCoverBitmap != null) {
            return cachedCoverBitmap
        }
        return try {
            val file = File(coverPath)
            if (!file.exists()) return null

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(coverPath, bounds)
            val maxDim = maxOf(bounds.outWidth, bounds.outHeight)
            var sampleSize = 1
            while (maxDim / sampleSize > 512) {
                sampleSize *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val bitmap = BitmapFactory.decodeFile(coverPath, decodeOpts)
            lastCoverPath = coverPath
            cachedCoverBitmap = bitmap
            bitmap
        } catch (_: Exception) {
            null
        }
    }

    private fun requestAudioFocusIfNeeded() {
        if (hasAudioFocus) return
        val am = audioManager ?: return
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAcceptsDelayedFocusGain(true)
                .setOnAudioFocusChangeListener(audioFocusListener)
                .build()
            focusRequest = req
            am.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(
                audioFocusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN
            )
        }
        hasAudioFocus = (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
    }

    private fun abandonAudioFocus() {
        if (!hasAudioFocus) return
        val am = audioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { am.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(audioFocusListener)
        }
        hasAudioFocus = false
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(noisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(noisyReceiver, filter)
        }
        noisyReceiverRegistered = true
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        try {
            unregisterReceiver(noisyReceiver)
        } catch (_: Exception) {
            // Receiver already unregistered.
        }
        noisyReceiverRegistered = false
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(4 * 60 * 60 * 1000L) // 4h safety cap
            }
        } catch (_: Exception) {
            // Ignore wake lock errors on restricted OEM ROMs.
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
            // Ignore release errors.
        }
    }

    private fun stopForegroundAndSelf() {
        unregisterNoisyReceiver()
        abandonAudioFocus()
        releaseWakeLock()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        unregisterNoisyReceiver()
        abandonAudioFocus()
        releaseWakeLock()
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

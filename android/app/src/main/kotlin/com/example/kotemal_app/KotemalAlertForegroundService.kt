package com.example.kotemal_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

class KotemalAlertForegroundService : Service() {
    companion object {
        private const val CHANNEL_ID = "kotemal_alerts_channel"
        private const val HIGH_PRIORITY_CHANNEL_ID = "kotemal_high_priority_alerts"
        private const val NOTIFICATION_ID = 2026
        private const val ALERT_NOTIFICATION_ID = 2027
        private const val WAKE_LOCK_TAG = "kotemal:alert_wakelock"
        private const val PING_WAKE_LOCK_TAG = "kotemal:alert_ping_wakelock"
        private const val EXTRA_RINGTONE_URI = "ringtone_uri"
        private const val ALERT_DURATION_MS = 5000L
        const val ACTION_ALERT_PING = "com.example.kotemal_app.ALERT_PING"

        fun ping(context: Context, ringtoneUri: String? = null) {
            val intent = Intent(context, KotemalAlertForegroundService::class.java).apply {
                action = ACTION_ALERT_PING
                putExtra(EXTRA_RINGTONE_URI, ringtoneUri)
            }
            ContextCompat.startForegroundService(context, intent)
        }

        /**
         * Crea los canales aunque el servicio aún no esté activo. Se invoca al
         * iniciar la Activity para que FCM encuentre el canal de alta prioridad
         * cuando entregue una notificación con la app cerrada.
         */
        fun ensureNotificationChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return

            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            val monitoringChannel = NotificationChannel(
                CHANNEL_ID,
                "Alertas K'OTEMAL",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Escucha de nuevos pedidos en tiempo real"
                setSound(null, null)
            }
            manager.createNotificationChannel(monitoringChannel)

            val alertSound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val alertAudioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val highPriorityChannel = NotificationChannel(
                HIGH_PRIORITY_CHANNEL_ID,
                "Alertas prioritarias K'OTEMAL",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Avisos de pedidos con sonido y vibración"
                setSound(alertSound, alertAudioAttributes)
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 300, 150, 300)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(highPriorityChannel)
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var pingWakeLock: PowerManager.WakeLock? = null
    private var alertRingtone: Ringtone? = null
    private var audioManager: AudioManager? = null
    private var currentTitle: String? = null
    private var currentText: String? = null
    private var isMonitoring = false
    private var stopAfterAlert = false
    private val alertHandler = Handler(Looper.getMainLooper())
    private var alertCleanup: Runnable? = null

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra("title") ?: currentTitle ?: "K'OTEMAL Activo"
        val text = intent?.getStringExtra("text") ?: currentText
            ?: "Escuchando nuevos pedidos en tiempo real"
        currentTitle = title
        currentText = text
        startForegroundWithNotification(title, text)
        acquireWakeLock()

        if (intent?.action == ACTION_ALERT_PING) {
            // Si sólo se inició para sonar, no deja un servicio permanente al terminar.
            stopAfterAlert = !isMonitoring
            playAlertPing(intent.getStringExtra(EXTRA_RINGTONE_URI))
        } else {
            isMonitoring = true
            stopAfterAlert = false
        }

        return START_STICKY
    }

    private fun startForegroundWithNotification(title: String, text: String) {
        ensureNotificationChannels(this)

        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun showHighPriorityAlert() {
        val defaultSound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val notification = NotificationCompat.Builder(this, HIGH_PRIORITY_CHANNEL_ID)
            .setContentTitle("K'OTEMAL · Nueva alerta")
            .setContentText("Escucha la alerta y revisa la actividad de tus pedidos.")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setSound(defaultSound)
            .setVibrate(longArrayOf(0, 300, 150, 300))
            .setAutoCancel(true)
            .build()
        val manager = getSystemService(NotificationManager::class.java)
        manager?.notify(ALERT_NOTIFICATION_ID, notification)
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = powerManager
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
            .apply {
                setReferenceCounted(false)
                acquire()
            }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
        wakeLock = null
    }

    @Suppress("DEPRECATION")
    private fun acquireAlertWakeLock() {
        try {
            if (pingWakeLock?.isHeld == true) {
                pingWakeLock?.release()
            }
        } catch (_: Exception) {}

        try {
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            pingWakeLock = powerManager
                .newWakeLock(
                    PowerManager.FULL_WAKE_LOCK or
                        PowerManager.ACQUIRE_CAUSES_WAKEUP or
                        PowerManager.ON_AFTER_RELEASE,
                    PING_WAKE_LOCK_TAG
                )
                .apply {
                    setReferenceCounted(false)
                    acquire(ALERT_DURATION_MS)
                }
        } catch (_: Exception) {}
    }

    @Suppress("DEPRECATION")
    private fun playAlertPing(ringtoneUri: String?) {
        alertCleanup?.let { alertHandler.removeCallbacks(it) }
        stopAlertPlayback()
        acquireAlertWakeLock()

        // El servicio reproduce aunque la Activity y su MethodChannel ya no existan.
        try {
            val manager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audioManager = manager
            manager.requestAudioFocus(
                audioFocusListener,
                AudioManager.STREAM_ALARM,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
            )
        } catch (_: Exception) {}

        showHighPriorityAlert()
        try {
            val defaultUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val uri = if (ringtoneUri.isNullOrBlank()) {
                defaultUri
            } else {
                Uri.parse(ringtoneUri)
            }
            val ringtone = RingtoneManager.getRingtone(this, uri)
                ?: RingtoneManager.getRingtone(this, defaultUri)
            ringtone?.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            ringtone?.play()
            alertRingtone = ringtone
        } catch (_: Exception) {}

        val cleanup = Runnable {
            stopAlertPlayback()
            if (stopAfterAlert && !isMonitoring) {
                stopAfterAlert = false
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        alertCleanup = cleanup
        alertHandler.postDelayed(cleanup, ALERT_DURATION_MS)
    }

    private fun stopAlertPlayback() {
        alertCleanup = null
        try {
            alertRingtone?.stop()
        } catch (_: Exception) {}
        alertRingtone = null

        try {
            audioManager?.abandonAudioFocus(audioFocusListener)
        } catch (_: Exception) {}
        audioManager = null

        try {
            if (pingWakeLock?.isHeld == true) {
                pingWakeLock?.release()
            }
        } catch (_: Exception) {}
        pingWakeLock = null
    }

    override fun onDestroy() {
        alertCleanup?.let { alertHandler.removeCallbacks(it) }
        stopAlertPlayback()
        releaseWakeLock()
        isMonitoring = false
        stopAfterAlert = false
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}

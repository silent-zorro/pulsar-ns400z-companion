package com.example.pulsar_ns400z_companion

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the app process at foreground priority while linked to the bike,
 * so Android (and OnePlus's battery manager in particular) doesn't freeze
 * the BLE connection or GPS when the screen turns off. The BLE work itself
 * stays in the Flutter engine; this service only holds the process up.
 */
class LinkService : Service() {
    companion object {
        private const val CHANNEL = "link"
        private const val ACTION_CHANNEL = "actions"
        private const val ID = 4001
        private var actionId = 5000

        private var lastText = "Connected"
        private var actionLabel: String? = null

        /** Adds (or with null removes) the notification's show/hide-turns button. */
        fun setAction(c: Context, label: String?) {
            if (actionLabel == label) return
            actionLabel = label
            if (running) c.getSystemService(NotificationManager::class.java).notify(ID, build(c, lastText))
        }

        fun start(c: Context, text: String, awake: Boolean = true) {
            val i = Intent(c, LinkService::class.java)
                .putExtra("text", text)
                .putExtra("awake", awake)
            ContextCompat.startForegroundService(c, i)
        }

        /** Changes the notification text and, when [awake] is given, the wake lock. */
        fun update(c: Context, text: String, awake: Boolean? = null) {
            if (!running) return
            lastText = text
            c.getSystemService(NotificationManager::class.java).notify(ID, build(c, text))
            if (awake != null) instance?.setAwake(awake)
        }

        fun stop(c: Context) {
            c.stopService(Intent(c, LinkService::class.java))
        }

        private var instance: LinkService? = null

        /** Stops everything: link, service and the app's process. */
        fun shutDown(c: Context) {
            App.setKeepAlive(c, false)
            c.getSystemService(NotificationManager::class.java).cancel(ID)
            stop(c)
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                android.os.Process.killProcess(android.os.Process.myPid())
            }, 400)
        }

        var running = false
            private set

        /** Whether the running service may use location (GPS) right now. */
        var hasLocation = false
            private set

        /**
         * Called when the app comes to the screen: a service that started in
         * the background without location can get it now.
         */
        fun upgradeIfNeeded(c: Context) {
            if (!running || hasLocation) return
            if (ContextCompat.checkSelfPermission(c, Manifest.permission.ACCESS_FINE_LOCATION) !=
                PackageManager.PERMISSION_GRANTED
            ) return
            try {
                ContextCompat.startForegroundService(
                    c, Intent(c, LinkService::class.java).putExtra("text", lastText)
                        .putExtra("awake", App.keepAlive(c)))
            } catch (_: Exception) {
            }
        }

        private fun channels(c: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = c.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Bike connection", NotificationManager.IMPORTANCE_LOW)
            )
            nm.createNotificationChannel(
                NotificationChannel(ACTION_CHANNEL, "Bike actions", NotificationManager.IMPORTANCE_HIGH)
            )
        }

        private fun build(c: Context, text: String): Notification {
            channels(c)
            val open = PendingIntent.getActivity(
                c, 0, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val b = NotificationCompat.Builder(c, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
                .setContentTitle("NS400Z companion")
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(open)
            val stop = PendingIntent.getBroadcast(
                c, 8, Intent(c, StopReceiver::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            b.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop", stop)
            actionLabel?.let { label ->
                val toggle = PendingIntent.getBroadcast(
                    c, 7, Intent(c, NavToggleReceiver::class.java),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                b.addAction(android.R.drawable.ic_menu_directions, label, toggle)
            }
            return b.build()
        }

        /** A plain informational notification (e.g. "Parking spot saved"). */
        fun notice(c: Context, title: String, text: String) {
            channels(c)
            val open = PendingIntent.getActivity(
                c, 3, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val n = NotificationCompat.Builder(c, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_mylocation)
                .setContentTitle(title)
                .setContentText(text)
                .setAutoCancel(true)
                .setContentIntent(open)
                .build()
            c.getSystemService(NotificationManager::class.java).notify(4200, n)
        }

        /** A tap-to-run notification for actions Android won't allow from the background. */
        fun actionNotification(c: Context, title: String, intent: Intent) {
            channels(c)
            val pi = PendingIntent.getActivity(
                c, actionId, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val n = NotificationCompat.Builder(c, ACTION_CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_directions)
                .setContentTitle(title)
                .setContentText("Requested from the bike — tap to open")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(pi)
                .build()
            c.getSystemService(NotificationManager::class.java).notify(actionId++, n)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // A null intent means Android restarted the service after killing the
        // process. That's only worth it mid-ride; otherwise stay stopped.
        if (intent == null) {
            if (!App.keepAlive(this)) {
                stopSelf()
                return START_NOT_STICKY
            }
            App.engine(this) // Dart reconnects and calls start() with the real state
        }
        val text = intent?.getStringExtra("text") ?: "Reconnecting to the bike…"
        lastText = text
        val awake = intent?.getBooleanExtra("awake", false) ?: false
        // Already in the foreground with location: just update. Calling
        // startForeground again from the background (a reconnect with the
        // screen off) makes Android drop the location part, and GPS stops.
        if (running && hasLocation) {
            getSystemService(NotificationManager::class.java).notify(ID, build(this, text))
            instance = this
            setAwake(awake)
            return START_STICKY
        }
        if (!goForeground(text)) {
            stopSelf()
            return START_NOT_STICKY
        }
        instance = this
        running = true
        setAwake(awake)
        return START_STICKY
    }

    /**
     * Android 14 only allows the location type while the app may use
     * location in the foreground, which isn't the case after a background
     * restart. Try with location first, then fall back to the Bluetooth type
     * alone, and never crash.
     */
    private fun goForeground(text: String): Boolean {
        val n = build(this, text)
        if (Build.VERSION.SDK_INT < 29) {
            return try {
                startForeground(ID, n); true
            } catch (_: Exception) {
                false
            }
        }
        val device = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        val types = mutableListOf<Int>()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            types += device or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
        }
        types += device
        for (t in types) {
            try {
                ServiceCompat.startForeground(this, ID, n, t)
                hasLocation = t and ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION != 0
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }

    private var wakeLock: PowerManager.WakeLock? = null

    /**
     * Keeps the CPU awake so crash detection keeps sampling the
     * accelerometer with the screen off. Only held while riding; the app
     * turns it off a few minutes after the bike disconnects.
     */
    fun setAwake(on: Boolean) {
        App.setKeepAlive(this, on)
        if (on) {
            if (wakeLock?.isHeld == true) return
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ns400z:link")
                .apply { acquire(6 * 60 * 60 * 1000L) }
        } else {
            wakeLock?.let { if (it.isHeld) it.release() }
            wakeLock = null
        }
    }

    /**
     * Swiped away from recents. Mid-ride (bike connected, or just dropped)
     * the link keeps going; otherwise the whole app stops.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (!App.keepAlive(this)) shutDown(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        hasLocation = false
        if (instance === this) instance = null
        setAwake(false)
        super.onDestroy()
    }
}

package com.example.pulsar_ns400z_companion

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.telephony.SmsManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/** The crash countdown notification, its "I'm OK" button, and the SOS SMS. */
object SosAlarm {
    private const val CHANNEL = "sos"
    private const val ID = 4100
    const val ACTION_OK = "com.example.pulsar_ns400z_companion.SOS_OK"

    private fun channel(c: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val ch = NotificationChannel(CHANNEL, "Crash alert", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Countdown before an SOS message is sent"
            enableVibration(true)
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build(),
            )
            setBypassDnd(true)
        }
        c.getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
    }

    fun show(c: Context, secondsLeft: Int, test: Boolean) {
        channel(c)
        val ok = PendingIntent.getBroadcast(
            c, 1, Intent(c, SosReceiver::class.java).setAction(ACTION_OK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = PendingIntent.getActivity(
            c, 2, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle(if (test) "TEST: crash detected" else "Crash detected")
            .setContentText("Sending SOS in $secondsLeft s — tap I'm OK to cancel")
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setOngoing(true)
            .setOnlyAlertOnce(secondsLeft < 30)
            .setContentIntent(open)
            .setFullScreenIntent(open, true)
            .addAction(0, "I'm OK", ok)
            .build()
        c.getSystemService(NotificationManager::class.java).notify(ID, n)
        if (secondsLeft % 5 == 0) vibrate(c)
    }

    fun cancel(c: Context) {
        c.getSystemService(NotificationManager::class.java).cancel(ID)
    }

    @Suppress("DEPRECATION")
    private fun vibrate(c: Context) {
        val v = c.getSystemService(Vibrator::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 400, 200, 400), -1))
        } else {
            v.vibrate(800)
        }
    }

    /** Returns how many numbers the message was handed to. */
    fun sendSms(c: Context, numbers: List<String>, text: String): Int {
        if (ContextCompat.checkSelfPermission(c, Manifest.permission.SEND_SMS) !=
            PackageManager.PERMISSION_GRANTED
        ) return 0
        val sms: SmsManager = if (Build.VERSION.SDK_INT >= 31) {
            c.getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION")
            SmsManager.getDefault()
        }
        var sent = 0
        for (n in numbers.map { it.trim() }.filter { it.isNotEmpty() }) {
            try {
                sms.sendMultipartTextMessage(n, null, sms.divideMessage(text), null, null)
                sent++
            } catch (_: Exception) {
            }
        }
        return sent
    }
}

class SosReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        if (i.action == SosAlarm.ACTION_OK) {
            SosAlarm.cancel(c)
            PhoneBridge.emit("sosCancel", emptyMap())
        }
    }
}

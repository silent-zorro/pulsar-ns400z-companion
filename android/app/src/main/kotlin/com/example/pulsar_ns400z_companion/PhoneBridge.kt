package com.example.pulsar_ns400z_companion

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.ContactsContract
import android.provider.Settings
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import android.view.KeyEvent
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Phone-side features the cluster needs, exposed to Dart over
 * `ns400z/phone` (methods) and `ns400z/phone_events` (events).
 */
object PhoneBridge : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private lateinit var app: Context
    var activity: Activity? = null
    var activityResumed = false

    private var callReceiver: BroadcastReceiver? = null
    private var lastCallState = TelephonyManager.EXTRA_STATE_IDLE
    private var sawOffhook = false
    private var outgoingCall = false
    private var ringingNumber = ""

    private var mediaController: MediaController? = null
    private val mediaCallback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = emitMedia()
        override fun onPlaybackStateChanged(state: PlaybackState?) = emitMedia()
        override fun onSessionDestroyed() {
            mediaController = null
            refreshMediaSessions()
        }
    }
    private val sessionsListener =
        MediaSessionManager.OnActiveSessionsChangedListener { list -> attachController(list) }

    /** Safe to call more than once; the first caller wins. */
    fun init(context: Context) {
        if (::app.isInitialized) return
        app = context.applicationContext
        registerCallReceiver()
        refreshMediaSessions()
    }

    fun emit(type: String, data: Map<String, Any?>) {
        main.post { sink?.success(data + ("type" to type)) }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        emitMedia()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "deviceInfo" -> result.success(
                    mapOf("sdk" to Build.VERSION.SDK_INT, "model" to Build.MODEL)
                )
                "status" -> result.success(status())
                "setVolume" -> {
                    setVolume(call.argument<Int>("level") ?: 5); result.success(null)
                }
                "acceptCall" -> result.success(acceptCall())
                "endCall" -> result.success(endCall())
                "media" -> result.success(mediaCommand(call.argument<String>("cmd") ?: ""))
                "launchMusic" -> {
                    launchMusic(); result.success(null)
                }
                "hasNotificationAccess" -> result.success(hasNotificationAccess())
                "openNotificationAccess" -> {
                    startSettings(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(null)
                }
                "isIgnoringBatteryOptimizations" -> result.success(isIgnoringBatteryOptimizations())
                "requestIgnoreBatteryOptimizations" -> {
                    requestIgnoreBatteryOptimizations(); result.success(null)
                }
                "startService" -> {
                    LinkService.start(app, call.argument<String>("text") ?: "Connected",
                        call.argument<Boolean>("awake") ?: true)
                    result.success(null)
                }
                "updateService" -> {
                    LinkService.update(app, call.argument<String>("text") ?: "",
                        call.argument<Boolean>("awake"))
                    result.success(null)
                }
                "logDir" -> result.success(app.filesDir.absolutePath)
                "driveAuthorize" -> DriveAuth.authorize(
                    app, activity, call.argument<Boolean>("interactive") ?: false, result)
                "driveClearToken" -> {
                    DriveAuth.clearToken(app, call.argument<String>("token") ?: ""); result.success(null)
                }
                "openUrl" -> {
                    val i = Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url") ?: ""))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    app.startActivity(i); result.success(null)
                }
                "setServiceAction" -> {
                    LinkService.setAction(app, call.argument<String>("label")); result.success(null)
                }
                "stopService" -> {
                    LinkService.stop(app); result.success(null)
                }
                "navigate" -> {
                    navigate(
                        call.argument<Double>("lat")!!, call.argument<Double>("lng")!!,
                        call.argument<String>("mode") ?: "l",
                        call.argument<String>("title") ?: "Navigate home",
                    )
                    result.success(null)
                }
                "resendNav" -> {
                    AlertListenerService.instance?.resendNavigation(); result.success(null)
                }
                "sosShow" -> {
                    SosAlarm.show(app, call.argument<Int>("seconds") ?: 30, call.argument<Boolean>("test") ?: false)
                    result.success(null)
                }
                "sosCancel" -> {
                    SosAlarm.cancel(app); result.success(null)
                }
                "sendSms" -> result.success(
                    SosAlarm.sendSms(app, call.argument<List<String>>("numbers") ?: emptyList(),
                        call.argument<String>("text") ?: "")
                )
                "showNotice" -> {
                    LinkService.notice(app, call.argument<String>("title") ?: "", call.argument<String>("text") ?: "")
                    result.success(null)
                }
                "refreshMedia" -> {
                    refreshMediaSessions(); emitMedia(); result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("bridge", e.message, null)
        }
    }

    // ---- status ----

    private fun status(): Map<String, Any> {
        val bm = app.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val battery = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        var signal = 0
        if (Build.VERSION.SDK_INT >= 28) {
            try {
                val tm = app.getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
                signal = tm.signalStrength?.level ?: 0
            } catch (_: Exception) {
            }
        }
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val headset = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
        }
        val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val dnd = nm.currentInterruptionFilter > NotificationManager.INTERRUPTION_FILTER_ALL
        val stream = volumeStream(am)
        val max = am.getStreamMaxVolume(stream).coerceAtLeast(1)
        val vol = Math.round(am.getStreamVolume(stream) * 10.0 / max).toInt()
        return mapOf(
            "battery" to battery, "signal" to signal, "headset" to headset,
            "dnd" to dnd, "volume" to vol,
        )
    }

    private fun volumeStream(am: AudioManager) =
        if (am.mode == AudioManager.MODE_IN_CALL || am.mode == AudioManager.MODE_IN_COMMUNICATION)
            AudioManager.STREAM_VOICE_CALL else AudioManager.STREAM_MUSIC

    private fun setVolume(level: Int) {
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val stream = volumeStream(am)
        val max = am.getStreamMaxVolume(stream)
        val target = Math.round(level.coerceIn(0, 10) * max / 10.0).toInt().coerceIn(0, max)
        am.setStreamVolume(stream, target, if (activityResumed) AudioManager.FLAG_SHOW_UI else 0)
    }

    // ---- calls ----

    private fun granted(p: String) =
        ContextCompat.checkSelfPermission(app, p) == PackageManager.PERMISSION_GRANTED

    private fun registerCallReceiver() {
        if (callReceiver != null) return
        callReceiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                val state = i.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
                // Without READ_CALL_LOG the number is missing; with it, the
                // broadcast arrives twice and only one copy has it.
                @Suppress("DEPRECATION")
                val number = i.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
                onCallState(state, number)
            }
        }
        ContextCompat.registerReceiver(
            app, callReceiver, IntentFilter(TelephonyManager.ACTION_PHONE_STATE_CHANGED),
            ContextCompat.RECEIVER_EXPORTED,
        )
    }

    private fun onCallState(state: String, number: String?) {
        if (number != null && number.isNotEmpty()) ringingNumber = number
        if (state == lastCallState && number == null) return
        val prev = lastCallState
        lastCallState = state
        when (state) {
            TelephonyManager.EXTRA_STATE_RINGING -> {
                sawOffhook = false
                emit("call", mapOf("state" to "incoming", "number" to ringingNumber, "name" to contactName(ringingNumber)))
            }
            TelephonyManager.EXTRA_STATE_OFFHOOK -> {
                // Duplicate OFFHOOK broadcasts must not flip an outgoing call
                // to "active".
                if (prev != TelephonyManager.EXTRA_STATE_OFFHOOK) {
                    outgoingCall = prev == TelephonyManager.EXTRA_STATE_IDLE
                }
                val outgoing = outgoingCall
                sawOffhook = true
                emit("call", mapOf(
                    "state" to if (outgoing) "outgoing" else "active",
                    "number" to if (outgoing) "" else ringingNumber,
                    "name" to if (outgoing) "" else contactName(ringingNumber),
                ))
            }
            TelephonyManager.EXTRA_STATE_IDLE -> {
                if (prev == TelephonyManager.EXTRA_STATE_RINGING && !sawOffhook) {
                    emit("missedCall", mapOf("number" to ringingNumber, "name" to contactName(ringingNumber)))
                }
                emit("call", mapOf("state" to "none", "number" to "", "name" to ""))
                ringingNumber = ""
                sawOffhook = false
            }
        }
    }

    fun contactName(number: String): String {
        if (number.isEmpty() || !granted(Manifest.permission.READ_CONTACTS)) return ""
        return try {
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
            app.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) ?: "" else "" } ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    @SuppressLint("MissingPermission")
    private fun acceptCall(): Boolean {
        if (Build.VERSION.SDK_INT < 26 || !granted(Manifest.permission.ANSWER_PHONE_CALLS)) return false
        val tm = app.getSystemService(Context.TELECOM_SERVICE) as TelecomManager
        @Suppress("DEPRECATION")
        tm.acceptRingingCall()
        return true
    }

    @SuppressLint("MissingPermission")
    private fun endCall(): Boolean {
        if (Build.VERSION.SDK_INT < 28 || !granted(Manifest.permission.ANSWER_PHONE_CALLS)) return false
        val tm = app.getSystemService(Context.TELECOM_SERVICE) as TelecomManager
        @Suppress("DEPRECATION")
        return tm.endCall()
    }

    // ---- media ----

    fun hasNotificationAccess(): Boolean {
        if (!::app.isInitialized) return false
        val flat = Settings.Secure.getString(app.contentResolver, "enabled_notification_listeners") ?: return false
        return flat.contains(ComponentName(app, AlertListenerService::class.java).flattenToString())
    }

    fun refreshMediaSessions() {
        if (!hasNotificationAccess()) return
        try {
            val msm = app.getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
            val component = ComponentName(app, AlertListenerService::class.java)
            msm.removeOnActiveSessionsChangedListener(sessionsListener)
            msm.addOnActiveSessionsChangedListener(sessionsListener, component, main)
            attachController(msm.getActiveSessions(component))
        } catch (_: SecurityException) {
        }
    }

    private fun attachController(list: List<MediaController>?) {
        // Prefer whichever session is actually playing.
        val pick = list?.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING }
            ?: list?.firstOrNull()
        if (pick?.sessionToken == mediaController?.sessionToken) return
        mediaController?.unregisterCallback(mediaCallback)
        mediaController = pick
        pick?.registerCallback(mediaCallback, main)
        emitMedia()
    }

    private fun emitMedia() {
        val c = mediaController
        val md = c?.metadata
        val ps = c?.playbackState
        val state = when (ps?.state) {
            PlaybackState.STATE_PLAYING, PlaybackState.STATE_BUFFERING -> "playing"
            null, PlaybackState.STATE_NONE, PlaybackState.STATE_STOPPED -> "none"
            else -> "paused"
        }
        emit("media", mapOf(
            "title" to (md?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: ""),
            "artist" to (md?.getString(MediaMetadata.METADATA_KEY_ARTIST)
                ?: md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST) ?: ""),
            "album" to (md?.getString(MediaMetadata.METADATA_KEY_ALBUM) ?: ""),
            "durationSec" to ((md?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L) / 1000).toInt(),
            "positionSec" to ((ps?.position ?: 0L).coerceAtLeast(0L) / 1000).toInt(),
            "state" to state,
            "app" to (c?.packageName ?: ""),
        ))
    }

    private fun mediaCommand(cmd: String): Boolean {
        val tc = mediaController?.transportControls
        if (tc != null) {
            when (cmd) {
                "play" -> tc.play()
                "pause" -> tc.pause()
                "next" -> tc.skipToNext()
                "previous" -> tc.skipToPrevious()
                "stop" -> tc.stop()
                else -> return false
            }
            return true
        }
        // No session we can see: fall back to a media key, which most
        // players honour.
        val code = when (cmd) {
            "play" -> KeyEvent.KEYCODE_MEDIA_PLAY
            "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "previous" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            "stop" -> KeyEvent.KEYCODE_MEDIA_STOP
            else -> return false
        }
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        return true
    }

    private fun launchMusic() {
        val pkg = mediaController?.packageName
        val intent = pkg?.let { app.packageManager.getLaunchIntentForPackage(it) }
            ?: Intent.makeMainSelectorActivity(Intent.ACTION_MAIN, Intent.CATEGORY_APP_MUSIC)
        openActivityOrNotify(intent, "Open music")
    }

    // ---- navigation ----

    private fun navigate(lat: Double, lng: Double, mode: String, title: String) {
        // mode=l is Google Maps' two-wheeler routing, w is walking.
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("google.navigation:q=$lat,$lng&mode=$mode"))
            .setPackage("com.google.android.apps.maps")
        openActivityOrNotify(intent, title)
    }

    /**
     * Android blocks activity launches from the background, so when the app
     * isn't on screen the action goes into a notification instead.
     */
    private fun openActivityOrNotify(intent: Intent, title: String) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (activityResumed) {
            try {
                app.startActivity(intent); return
            } catch (_: Exception) {
            }
        }
        LinkService.actionNotification(app, title, intent)
    }

    // ---- settings helpers ----

    private fun isIgnoringBatteryOptimizations(): Boolean {
        val pm = app.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(app.packageName)
    }

    @SuppressLint("BatteryLife")
    private fun requestIgnoreBatteryOptimizations() {
        startSettings(
            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${app.packageName}"))
        )
    }

    private fun startSettings(intent: Intent) {
        val a = activity
        if (a != null) a.startActivity(intent)
        else app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

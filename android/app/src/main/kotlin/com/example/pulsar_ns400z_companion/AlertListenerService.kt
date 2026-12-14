package com.example.pulsar_ns400z_companion

import android.app.Notification
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Notification access does three jobs: Android requires it before an app
 * may read other apps' media sessions (music on the cluster); it lets SMS
 * and WhatsApp notifications become cluster alerts; and it is how Google
 * Maps' turn-by-turn guidance reaches the cluster.
 */
class AlertListenerService : NotificationListenerService() {
    companion object {
        const val MAPS = "com.google.android.apps.maps"
        var instance: AlertListenerService? = null
            private set
    }

    private val recent = LinkedHashMap<String, Long>()
    private var navKey: String? = null

    override fun onListenerConnected() {
        instance = this
        PhoneBridge.init(applicationContext)
        PhoneBridge.refreshMediaSessions()
        resendNavigation()
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
    }

    /** Re-emits the current Maps guidance, e.g. right after the bike connects. */
    fun resendNavigation() {
        try {
            activeNotifications?.firstOrNull { isMapsNavigation(it) }?.let { emitNavigation(it) }
        } catch (_: Exception) {
        }
    }

    private fun isMapsNavigation(sbn: StatusBarNotification): Boolean {
        if (sbn.packageName != MAPS) return false
        val n = sbn.notification ?: return false
        return n.category == Notification.CATEGORY_NAVIGATION ||
            n.flags and Notification.FLAG_ONGOING_EVENT != 0
    }

    private fun emitNavigation(sbn: StatusBarNotification) {
        val e = sbn.notification.extras ?: return
        fun s(k: String) = e.getCharSequence(k)?.toString()?.trim().orEmpty()
        navKey = sbn.key
        PhoneBridge.emit("nav", mapOf(
            "active" to true,
            "title" to s(Notification.EXTRA_TITLE),
            "text" to s(Notification.EXTRA_TEXT),
            "sub" to listOf(
                s(Notification.EXTRA_SUB_TEXT), s(Notification.EXTRA_INFO_TEXT),
                s(Notification.EXTRA_BIG_TEXT), s(Notification.EXTRA_SUMMARY_TEXT),
            ).filter { it.isNotEmpty() }.joinToString(" · "),
            // Newer Maps shows the route as a progress bar in metres.
            "progress" to e.getInt(Notification.EXTRA_PROGRESS, 0),
            "progressMax" to e.getInt(Notification.EXTRA_PROGRESS_MAX, 0),
        ))
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (isMapsNavigation(sbn)) {
            emitNavigation(sbn)
            return
        }
        val n = sbn.notification ?: return
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        if (n.flags and Notification.FLAG_ONGOING_EVENT != 0) return

        val pkg = sbn.packageName
        val type = when {
            pkg == Telephony.Sms.getDefaultSmsPackage(this) -> "sms"
            pkg == "com.whatsapp" || pkg == "com.whatsapp.w4b" -> "whatsapp"
            else -> return
        }
        val extras = n.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        if (title.isEmpty()) return

        // Messaging apps re-post the same notification as it updates.
        val key = "$pkg|$title|$text"
        val now = System.currentTimeMillis()
        recent.entries.removeIf { now - it.value > 60_000 }
        if (recent.containsKey(key)) return
        recent[key] = now

        PhoneBridge.emit("alert", mapOf("kind" to type, "from" to title, "text" to text))
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        if (sbn.packageName == MAPS && sbn.key == navKey) {
            navKey = null
            PhoneBridge.emit("nav", mapOf("active" to false))
        }
    }
}

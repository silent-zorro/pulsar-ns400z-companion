package com.example.pulsar_ns400z_companion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** The "Show/Hide turns on bike" notification button. */
class NavToggleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        PhoneBridge.emit("navToggle", emptyMap())
    }
}

package com.example.pulsar_ns400z_companion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** The "Stop" button on the connection notification: closes the app fully. */
class StopReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        LinkService.shutDown(context)
    }
}

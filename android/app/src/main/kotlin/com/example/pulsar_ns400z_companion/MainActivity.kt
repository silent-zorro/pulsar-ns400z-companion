package com.example.pulsar_ns400z_companion

import android.content.Intent
import android.os.Bundle
import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Shows the engine that [App] keeps running; closing the screen leaves it running. */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = App.engine(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        PhoneBridge.activity = this
    }

    @Deprecated("Needed for the Google sign-in screen result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (DriveAuth.onActivityResult(this, requestCode, data)) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onResume() {
        super.onResume()
        PhoneBridge.activityResumed = true
        LinkService.upgradeIfNeeded(this)
        // Notification access may have just been granted in Settings.
        PhoneBridge.refreshMediaSessions()
    }

    override fun onPause() {
        PhoneBridge.activityResumed = false
        super.onPause()
    }

    override fun onDestroy() {
        if (PhoneBridge.activity === this) PhoneBridge.activity = null
        super.onDestroy()
    }
}

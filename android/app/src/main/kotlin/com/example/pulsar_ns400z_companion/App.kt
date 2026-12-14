package com.example.pulsar_ns400z_companion

import android.app.Application
import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Owns the Flutter engine, which holds the bike link.
 *
 * The engine is started only when it's needed: when the rider opens the
 * app, or when Android restarts the service in the middle of a ride.
 * Android also starts this process on its own just to deliver
 * notifications to our listener; on those starts nothing else runs.
 * (Starting the engine on every one of those restarts the app 100+ times a
 * day in the background, which drained the battery.)
 */
class App : Application() {
    companion object {
        const val ENGINE_ID = "main"
        private const val PREFS = "ns400z_native"
        private const val KEEP_ALIVE = "keep_alive"

        /** The running engine, starting it if needed. */
        fun engine(c: Context): FlutterEngine {
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
            val engine = FlutterEngine(c.applicationContext)
            val messenger = engine.dartExecutor.binaryMessenger
            MethodChannel(messenger, "ns400z/phone").setMethodCallHandler(PhoneBridge)
            EventChannel(messenger, "ns400z/phone_events").setStreamHandler(PhoneBridge)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
            return engine
        }

        /** True while riding: only then is a background restart worth it. */
        fun keepAlive(c: Context): Boolean =
            c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEEP_ALIVE, false)

        fun setKeepAlive(c: Context, on: Boolean) {
            c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEEP_ALIVE, on).apply()
        }
    }

    override fun onCreate() {
        super.onCreate()
        PhoneBridge.init(this)
    }
}

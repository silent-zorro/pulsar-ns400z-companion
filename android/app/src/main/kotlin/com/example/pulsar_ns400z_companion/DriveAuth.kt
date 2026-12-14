package com.example.pulsar_ns400z_companion

import android.app.Activity
import android.content.Context
import android.content.Intent
import com.google.android.gms.auth.GoogleAuthUtil
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.Scope
import io.flutter.plugin.common.MethodChannel

/**
 * Gets a Google Drive access token through Play services.
 *
 * Scope is drive.file: the app sees only files it created itself, never
 * the rest of the rider's Drive. The first call shows Google's consent
 * screen; later calls return a fresh token silently, also in the
 * background.
 */
object DriveAuth {
    private const val SCOPE = "https://www.googleapis.com/auth/drive.file"
    private const val REQ = 4711
    private var pending: MethodChannel.Result? = null

    fun authorize(app: Context, activity: Activity?, interactive: Boolean, result: MethodChannel.Result) {
        val req = AuthorizationRequest.builder().setRequestedScopes(listOf(Scope(SCOPE))).build()
        Identity.getAuthorizationClient(app).authorize(req)
            .addOnSuccessListener { r ->
                if (!r.hasResolution()) {
                    result.success(tokenMap(r))
                    return@addOnSuccessListener
                }
                val pi = r.pendingIntent
                if (!interactive || activity == null || pi == null) {
                    result.success(null) // needs the rider to sign in from the app
                    return@addOnSuccessListener
                }
                pending?.success(null)
                pending = result
                try {
                    @Suppress("DEPRECATION")
                    activity.startIntentSenderForResult(pi.intentSender, REQ, null, 0, 0, 0, null)
                } catch (e: Exception) {
                    pending = null
                    result.error("drive", e.message, null)
                }
            }
            .addOnFailureListener { e ->
                // Status 10 (DEVELOPER_ERROR) means the Google Cloud setup
                // for this app's package and signing key isn't finished.
                result.error("drive", e.message, (e as? ApiException)?.statusCode)
            }
    }

    /** From MainActivity.onActivityResult; true if it was ours. */
    fun onActivityResult(activity: Activity, requestCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ) return false
        val res = pending ?: return true
        pending = null
        try {
            res.success(tokenMap(Identity.getAuthorizationClient(activity).getAuthorizationResultFromIntent(data)))
        } catch (_: Exception) {
            res.success(null) // the rider backed out
        }
        return true
    }

    /** Drops a token Google rejected, so the next call fetches a new one. */
    fun clearToken(app: Context, token: String) {
        Thread {
            try {
                GoogleAuthUtil.clearToken(app, token)
            } catch (_: Exception) {
            }
        }.start()
    }

    private fun tokenMap(r: AuthorizationResult): Map<String, Any?> =
        mapOf("token" to r.accessToken, "email" to r.toGoogleSignInAccount()?.email)
}

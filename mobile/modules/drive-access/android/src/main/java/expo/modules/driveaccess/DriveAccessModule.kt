package expo.modules.driveaccess

import android.app.Activity
import android.util.AtomicFile
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import expo.modules.kotlin.Promise
import expo.modules.kotlin.functions.Queues
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import java.io.File
import java.io.FileNotFoundException

class DriveAccessModule : Module() {
  private var pendingAuthorization: Promise? = null

  override fun definition() = ModuleDefinition {
    Name("RejoinDriveAccess")

    AsyncFunction("authorize") { interactive: Boolean, promise: Promise ->
      val activity = appContext.currentActivity
      if (activity == null || pendingAuthorization != null) {
        promise.reject("AUTH_UNAVAILABLE", "Google authorization is unavailable.", null)
        return@AsyncFunction
      }
      val request = AuthorizationRequest.builder()
        .setRequestedScopes(listOf(Scope("https://www.googleapis.com/auth/drive.appdata")))
        .build()
      pendingAuthorization = promise
      Identity.getAuthorizationClient(activity).authorize(request)
        .addOnSuccessListener { result ->
          val resolution = result.pendingIntent
          if (!result.hasResolution() || !interactive) {
            pendingAuthorization = null
            promise.resolve(result.accessToken)
          } else if (resolution == null) {
            rejectAuthorization("Google did not supply an authorization prompt.", null)
          } else {
            try {
              activity.startIntentSenderForResult(resolution.intentSender, AUTH_REQUEST, null, 0, 0, 0)
            } catch (error: Exception) {
              rejectAuthorization("Could not open Google authorization.", error)
            }
          }
        }
        .addOnFailureListener { error ->
          rejectAuthorization("Google authorization failed.", error)
        }
    }.runOnQueue(Queues.MAIN)

    OnActivityResult { activity, result ->
      if (result.requestCode == AUTH_REQUEST) {
        val promise = pendingAuthorization
        pendingAuthorization = null
        if (result.resultCode != Activity.RESULT_OK) {
          promise?.resolve(null)
        } else {
          try {
            val authorization = Identity.getAuthorizationClient(activity)
              .getAuthorizationResultFromIntent(result.data)
            promise?.resolve(authorization.accessToken)
          } catch (error: Exception) {
            promise?.reject("AUTH_FAILED", "Google authorization failed.", error)
          }
        }
      }
    }

    AsyncFunction("readSnapshot") {
      try {
        snapshot().openRead().bufferedReader(Charsets.UTF_8).use { it.readText() }
      } catch (_: FileNotFoundException) {
        null
      }
    }

    AsyncFunction("saveSnapshot") { text: String ->
      val file = snapshot()
      val stream = file.startWrite()
      try {
        stream.write(text.toByteArray(Charsets.UTF_8))
        file.finishWrite(stream)
      } catch (error: Exception) {
        file.failWrite(stream)
        throw error
      }
    }

    AsyncFunction("clearSnapshot") { snapshot().delete() }
  }

  private fun rejectAuthorization(message: String, error: Exception?) {
    val promise = pendingAuthorization
    pendingAuthorization = null
    promise?.reject("AUTH_FAILED", message, error)
  }

  private fun snapshot(): AtomicFile {
    val context = requireNotNull(appContext.reactContext)
    return AtomicFile(File(context.noBackupFilesDir, "rejoin-sessions.json"))
  }

  companion object {
    private const val AUTH_REQUEST = 0x5110
  }
}

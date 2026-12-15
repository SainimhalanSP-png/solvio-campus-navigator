package app.solvio.campus

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.ar.core.ArCoreApk
import com.google.ar.core.exceptions.UnavailableDeviceNotCompatibleException
import com.google.ar.core.exceptions.UnavailableUserDeclinedInstallationException
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter <-> ARCore glue.
 *  - method channel "solvio/ar": availability, install, camera (permission)
 *  - event channel "solvio/ar/frames": camera pose + matrices every frame, and QR signs it reads
 *  - platform view "solvio/ar-view": the ARCore camera feed
 * Everything runs on the phone; nothing is sent to Google or anywhere else.
 */
class ArBridge(private val activity: Activity, engine: FlutterEngine) {
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var pendingCamera: MethodChannel.Result? = null

    init {
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "solvio/ar").setMethodCallHandler { call, result ->
            when (call.method) {
                "availability" -> availability(result, 0)
                "install" -> install(result)
                "camera" -> camera(result)
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "solvio/ar/frames").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink = events
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
        engine.platformViewsController.registry.registerViewFactory("solvio/ar-view", ArViewFactory(activity) { event -> emit(event) })
    }

    private fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }

    /** "supported" (ready), "needs_install", or "unsupported". ARCore may need a moment to decide. */
    private fun availability(result: MethodChannel.Result, attempt: Int) {
        val a = try {
            ArCoreApk.getInstance().checkAvailability(activity)
        } catch (e: Exception) {
            result.success("unsupported"); return
        }
        when {
            a.isTransient && attempt < 20 -> main.postDelayed({ availability(result, attempt + 1) }, 200)
            a == ArCoreApk.Availability.SUPPORTED_INSTALLED -> result.success("supported")
            a == ArCoreApk.Availability.SUPPORTED_APK_TOO_OLD || a == ArCoreApk.Availability.SUPPORTED_NOT_INSTALLED -> result.success("needs_install")
            else -> result.success("unsupported")
        }
    }

    /** Opens the Play Store page for Google Play Services for AR when needed. */
    private fun install(result: MethodChannel.Result) {
        try {
            when (ArCoreApk.getInstance().requestInstall(activity, true)) {
                ArCoreApk.InstallStatus.INSTALLED -> result.success("installed")
                else -> result.success("requested")
            }
        } catch (e: UnavailableUserDeclinedInstallationException) {
            result.success("declined")
        } catch (e: UnavailableDeviceNotCompatibleException) {
            result.success("unsupported")
        } catch (e: Exception) {
            result.success("error")
        }
    }

    private fun camera(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            result.success(true); return
        }
        pendingCamera?.success(false)
        pendingCamera = result
        ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.CAMERA), CAMERA_REQUEST)
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != CAMERA_REQUEST) return
        pendingCamera?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pendingCamera = null
    }

    companion object {
        private const val CAMERA_REQUEST = 4711
    }
}

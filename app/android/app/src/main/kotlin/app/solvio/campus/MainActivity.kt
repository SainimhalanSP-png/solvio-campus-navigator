package app.solvio.campus

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var ar: ArBridge? = null
    private var media: MediaBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ar = ArBridge(this, flutterEngine)
        media = MediaBridge(this, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "solvio/inbox").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    InboxWorker.start(applicationContext, call.argument<String>("server") ?: "")
                    result.success(null)
                }
                "stop" -> {
                    InboxWorker.stop(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        ar?.onPermissionResult(requestCode, grantResults)
        media?.onPermissionResult(requestCode, grantResults)
    }
}

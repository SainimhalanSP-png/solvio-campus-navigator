package app.solvio.campus

import android.app.Activity
import android.app.Application
import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.os.Bundle
import android.os.SystemClock
import android.view.Surface
import android.view.View
import android.view.WindowManager
import com.google.ar.core.Config
import com.google.ar.core.Coordinates2d
import com.google.ar.core.DepthPoint
import com.google.ar.core.Frame
import com.google.ar.core.Plane
import com.google.ar.core.Point
import com.google.ar.core.Pose
import com.google.ar.core.Session
import com.google.ar.core.TrackingState
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.sqrt

class ArViewFactory(private val activity: Activity, private val emit: (Map<String, Any?>) -> Unit) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView = ArPlatformView(activity, emit)
}

/**
 * The ARCore camera view. ARCore tracks the phone's motion from the camera and motion sensors (visual-inertial
 * odometry), to within centimetres over a corridor. Each frame we send Flutter the camera's view and projection
 * matrices so it can draw arrows pinned to the floor, plus the floor height. QR signs are read from ARCore's own
 * camera images with ML Kit, and located on the wall with ARCore hit tests (depth or detected planes), so one scan
 * fixes where the phone is on the campus map and which way it faces.
 */
class ArPlatformView(private val activity: Activity, private val emit: (Map<String, Any?>) -> Unit) :
    PlatformView, GLSurfaceView.Renderer, Application.ActivityLifecycleCallbacks {

    private val surface = GLSurfaceView(activity)
    private var session: Session? = null
    private val background = BackgroundRenderer()
    private var width = 1
    private var height = 1
    private var lastEmit = 0L
    private var paused = false

    // QR reading: one image at a time, a few times a second.
    private val scanner = BarcodeScanning.getClient(BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build())
    @Volatile private var scanning = false
    private var lastScan = 0L
    @Volatile private var pendingQr: PendingQr? = null

    private class PendingQr(val raw: String, val corners: FloatArray, val imageW: Int, val imageH: Int, val pose: Pose)

    init {
        surface.preserveEGLContextOnPause = true
        surface.setEGLContextClientVersion(2)
        surface.setEGLConfigChooser(8, 8, 8, 8, 16, 0)
        surface.setRenderer(this)
        surface.renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
        activity.application.registerActivityLifecycleCallbacks(this)
        try {
            val s = Session(activity)
            val config = Config(s).apply {
                focusMode = Config.FocusMode.AUTO
                planeFindingMode = Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL
                updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                lightEstimationMode = Config.LightEstimationMode.DISABLED
                if (s.isDepthModeSupported(Config.DepthMode.AUTOMATIC)) depthMode = Config.DepthMode.AUTOMATIC
            }
            s.configure(config)
            session = s
            resume()
        } catch (e: Exception) {
            emit(mapOf("type" to "error", "message" to (e.message ?: e.javaClass.simpleName)))
        }
    }

    override fun getView(): View = surface

    override fun dispose() {
        activity.application.unregisterActivityLifecycleCallbacks(this)
        surface.onPause()
        session?.let {
            it.pause()
            it.close()
        }
        session = null
        scanner.close()
    }

    private fun resume() {
        try {
            session?.resume()
            surface.onResume()
            paused = false
        } catch (e: Exception) {
            emit(mapOf("type" to "error", "message" to (e.message ?: e.javaClass.simpleName)))
        }
    }

    private fun pause() {
        surface.onPause()
        session?.pause()
        paused = true
    }

    // ---- Activity lifecycle: ARCore must pause with the app --------------------------------------------------
    override fun onActivityPaused(a: Activity) {
        if (a === activity && !paused) pause()
    }

    override fun onActivityResumed(a: Activity) {
        if (a === activity && paused) resume()
    }

    override fun onActivityCreated(a: Activity, b: Bundle?) {}
    override fun onActivityStarted(a: Activity) {}
    override fun onActivityStopped(a: Activity) {}
    override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
    override fun onActivityDestroyed(a: Activity) {}

    // ---- Rendering ------------------------------------------------------------------------------------------
    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        background.create()
        session?.setCameraTextureName(background.textureId)
    }

    override fun onSurfaceChanged(gl: GL10?, w: Int, h: Int) {
        width = w
        height = h
        GLES20.glViewport(0, 0, w, h)
        session?.setDisplayGeometry(displayRotation(), w, h)
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT or GLES20.GL_DEPTH_BUFFER_BIT)
        val s = session ?: return
        val frame = try {
            s.update()
        } catch (e: Exception) {
            return
        }
        background.draw(frame)
        val camera = frame.camera
        val now = SystemClock.uptimeMillis()

        if (camera.trackingState == TrackingState.TRACKING) {
            pendingQr?.let { locateQr(frame, it) }
            if (now - lastScan > 300 && !scanning) {
                lastScan = now
                scan(frame)
            }
        }

        if (now - lastEmit < 30) return // ~30 updates a second is plenty for drawing
        lastEmit = now
        val view = FloatArray(16)
        val proj = FloatArray(16)
        camera.getViewMatrix(view, 0)
        camera.getProjectionMatrix(proj, 0, 0.05f, 200f)
        val p = camera.displayOrientedPose
        emit(
            mapOf(
                "type" to "frame",
                "tracking" to camera.trackingState.name.lowercase(),
                "reason" to camera.trackingFailureReason.name.lowercase(),
                "view" to view.map { it.toDouble() },
                "proj" to proj.map { it.toDouble() },
                "pos" to listOf(p.tx().toDouble(), p.ty().toDouble(), p.tz().toDouble()),
                "forward" to forwardOf(p).let { listOf(it[0].toDouble(), it[1].toDouble()) },
                "floorY" to floorBelow(s, p.ty()),
                "width" to width,
                "height" to height,
            )
        )
    }

    /** Height of the floor under the phone: the detected horizontal surface 0.6–2.2 m below, largest first. */
    private fun floorBelow(s: Session, cameraY: Float): Double? {
        var best: Plane? = null
        for (plane in s.getAllTrackables(Plane::class.java)) {
            if (plane.trackingState != TrackingState.TRACKING || plane.subsumedBy != null) continue
            if (plane.type != Plane.Type.HORIZONTAL_UPWARD_FACING) continue
            val drop = cameraY - plane.centerPose.ty()
            if (drop < 0.6f || drop > 2.2f) continue
            if (best == null || plane.extentX * plane.extentZ > best.extentX * best.extentZ) best = plane
        }
        return best?.centerPose?.ty()?.toDouble()
    }

    /** Horizontal direction the camera looks (x, z), unit length. */
    private fun forwardOf(p: Pose): FloatArray {
        val z = p.zAxis // camera looks down -Z
        val fx = -z[0]
        val fz = -z[2]
        val len = sqrt(fx * fx + fz * fz).coerceAtLeast(1e-4f)
        return floatArrayOf(fx / len, fz / len)
    }

    // ---- QR signs -------------------------------------------------------------------------------------------
    private fun scan(frame: Frame) {
        val image = try {
            frame.acquireCameraImage()
        } catch (e: Exception) {
            return
        }
        scanning = true
        val pose = frame.camera.pose
        val w = image.width
        val h = image.height
        val input = InputImage.fromMediaImage(image, imageRotation())
        scanner.process(input)
            .addOnSuccessListener { codes ->
                val code = codes.firstOrNull { it.rawValue != null && it.cornerPoints?.size == 4 }
                if (code != null) {
                    val rot = imageRotation()
                    val corners = FloatArray(8)
                    code.cornerPoints!!.forEachIndexed { i, pt ->
                        val (x, y) = unrotate(pt.x.toFloat(), pt.y.toFloat(), rot, w, h)
                        corners[i * 2] = x
                        corners[i * 2 + 1] = y
                    }
                    pendingQr = PendingQr(code.rawValue!!, corners, w, h, pose)
                }
            }
            .addOnCompleteListener {
                image.close()
                scanning = false
            }
    }

    /** ML Kit reports points in the upright image; ARCore wants the sensor's own pixel grid. */
    private fun unrotate(u: Float, v: Float, rotation: Int, w: Int, h: Int): Pair<Float, Float> = when (rotation) {
        90 -> Pair(v, h - 1 - u)
        180 -> Pair(w - 1 - u, h - 1 - v)
        270 -> Pair(w - 1 - v, u)
        else -> Pair(u, v)
    }

    /** Finds the sign on the wall: its centre in 3D and which way it faces. Runs on the GL thread. */
    private fun locateQr(frame: Frame, q: PendingQr) {
        pendingQr = null
        val pose = frame.camera.pose
        // The phone moved since the image was taken: wait for a fresher sighting rather than guess.
        val moved = sqrt(sq(pose.tx() - q.pose.tx()) + sq(pose.ty() - q.pose.ty()) + sq(pose.tz() - q.pose.tz()))
        if (moved > 0.05f) return

        val view = FloatArray(8)
        frame.transformCoordinates2d(Coordinates2d.IMAGE_PIXELS, q.corners, Coordinates2d.VIEW, view)
        val cx = (view[0] + view[2] + view[4] + view[6]) / 4
        val cy = (view[1] + view[3] + view[5] + view[7]) / 4

        val centre = hitOnSurface(frame, cx, cy)
        val tl = hitOnSurface(frame, view[0], view[1])
        val tr = hitOnSurface(frame, view[2], view[3])
        val fwd = forwardOf(pose)

        var position: FloatArray? = centre?.let { floatArrayOf(it.tx(), it.ty(), it.tz()) }
        var normal: FloatArray? = null
        var quality = "camera"
        // Best: the top edge of the code on the wall gives the wall's direction exactly.
        if (tl != null && tr != null) {
            val ex = tr.tx() - tl.tx()
            val ez = tr.tz() - tl.tz()
            val len = sqrt(ex * ex + ez * ez)
            if (len > 0.03f) {
                var nx = ez / len
                var nz = -ex / len
                if (nx * fwd[0] + nz * fwd[1] > 0) { nx = -nx; nz = -nz } // face the phone
                normal = floatArrayOf(nx, nz)
                quality = "edge"
                if (position == null) position = floatArrayOf((tl.tx() + tr.tx()) / 2, (tl.ty() + tr.ty()) / 2, (tl.tz() + tr.tz()) / 2)
            }
        }
        // Next best: the surface normal at the centre (a detected wall plane or a depth point).
        if (normal == null && centre != null) {
            val y = centre.yAxis
            val len = sqrt(y[0] * y[0] + y[2] * y[2])
            if (len > 0.7f) {
                normal = floatArrayOf(y[0] / len, y[2] / len)
                quality = "surface"
            }
        }
        // Last resort: assume the phone faces the sign squarely from about a metre away.
        if (position == null) position = floatArrayOf(pose.tx() + fwd[0] * 0.9f, pose.ty(), pose.tz() + fwd[1] * 0.9f)
        if (normal == null) normal = floatArrayOf(-fwd[0], -fwd[1])

        emit(
            mapOf(
                "type" to "qr",
                "raw" to q.raw,
                "position" to position.map { it.toDouble() },
                "normal" to normal.map { it.toDouble() },
                "quality" to quality,
                "camera" to listOf(pose.tx().toDouble(), pose.ty().toDouble(), pose.tz().toDouble()),
            )
        )
    }

    private fun hitOnSurface(frame: Frame, x: Float, y: Float): Pose? {
        if (x < 0 || y < 0 || x > width || y > height) return null
        for (hit in frame.hitTest(x, y)) {
            val t = hit.trackable
            val ok = when (t) {
                is Plane -> t.type == Plane.Type.VERTICAL && t.isPoseInPolygon(hit.hitPose)
                is DepthPoint -> true
                is Point -> t.orientationMode == Point.OrientationMode.ESTIMATED_SURFACE_NORMAL
                else -> false
            }
            if (ok && hit.distance < 6f) return hit.hitPose
        }
        return null
    }

    private fun sq(v: Float) = v * v

    // ---- Orientation helpers ---------------------------------------------------------------------------------
    @Suppress("DEPRECATION")
    private fun displayRotation(): Int =
        (activity.getSystemService(Context.WINDOW_SERVICE) as WindowManager).defaultDisplay.rotation

    private fun imageRotation(): Int {
        val s = session ?: return 90
        return try {
            val manager = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val sensor = manager.getCameraCharacteristics(s.cameraConfig.cameraId).get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
            val display = when (displayRotation()) {
                Surface.ROTATION_90 -> 90
                Surface.ROTATION_180 -> 180
                Surface.ROTATION_270 -> 270
                else -> 0
            }
            (sensor - display + 360) % 360
        } catch (e: Exception) {
            90
        }
    }
}

/** Draws ARCore's camera image full screen. */
private class BackgroundRenderer {
    var textureId = -1
        private set
    private var program = 0
    private var aPos = 0
    private var aTex = 0
    private val quad: FloatBuffer = floats(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val texCoords: FloatBuffer = floats(FloatArray(8))

    fun create() {
        val t = IntArray(1)
        GLES20.glGenTextures(1, t, 0)
        textureId = t[0]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        val vs = shader(GLES20.GL_VERTEX_SHADER, """
            attribute vec4 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            void main() { gl_Position = a_Position; v_TexCoord = a_TexCoord; }
        """.trimIndent())
        val fs = shader(GLES20.GL_FRAGMENT_SHADER, """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 v_TexCoord;
            uniform samplerExternalOES s_Texture;
            void main() { gl_FragColor = texture2D(s_Texture, v_TexCoord); }
        """.trimIndent())
        program = GLES20.glCreateProgram()
        GLES20.glAttachShader(program, vs)
        GLES20.glAttachShader(program, fs)
        GLES20.glLinkProgram(program)
        aPos = GLES20.glGetAttribLocation(program, "a_Position")
        aTex = GLES20.glGetAttribLocation(program, "a_TexCoord")
    }

    fun draw(frame: Frame) {
        if (frame.hasDisplayGeometryChanged()) {
            quad.position(0)
            texCoords.position(0)
            frame.transformCoordinates2d(Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES, quad, Coordinates2d.TEXTURE_NORMALIZED, texCoords)
        }
        if (frame.timestamp == 0L) return
        GLES20.glDisable(GLES20.GL_DEPTH_TEST)
        GLES20.glDepthMask(false)
        GLES20.glUseProgram(program)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
        quad.position(0)
        texCoords.position(0)
        GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 0, quad)
        GLES20.glVertexAttribPointer(aTex, 2, GLES20.GL_FLOAT, false, 0, texCoords)
        GLES20.glEnableVertexAttribArray(aPos)
        GLES20.glEnableVertexAttribArray(aTex)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPos)
        GLES20.glDisableVertexAttribArray(aTex)
        GLES20.glDepthMask(true)
        GLES20.glEnable(GLES20.GL_DEPTH_TEST)
    }

    private fun shader(type: Int, src: String): Int {
        val s = GLES20.glCreateShader(type)
        GLES20.glShaderSource(s, src)
        GLES20.glCompileShader(s)
        return s
    }

    companion object {
        fun floats(a: FloatArray): FloatBuffer =
            ByteBuffer.allocateDirect(a.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(a); position(0) }
    }
}


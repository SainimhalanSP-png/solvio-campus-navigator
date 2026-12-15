package app.solvio.campus

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.xmlpull.v1.XmlPullParser
import android.util.Xml
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import java.util.zip.ZipFile

/**
 * Everything the app needs to show and record media, using only Android itself (no extra libraries):
 * PDF pages (PdfRenderer), the text of Word files (.docx is a zip of XML), handing other files to
 * another app, and voice messages (MediaRecorder / MediaPlayer). All of it stays on the phone.
 */
class MediaBridge(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "solvio/media")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor() // PdfRenderer is not thread-safe: one at a time
    private val pdfs = HashMap<String, Pair<ParcelFileDescriptor, PdfRenderer>>()

    private var recorder: MediaRecorder? = null
    private var recordingFile: File? = null
    private var recordingStarted = 0L
    private var player: MediaPlayer? = null
    private var playingPath: String? = null
    private var micResult: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                handle(call, result)
            } catch (e: Exception) {
                result.error("media", e.message ?: "Something went wrong", null)
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "cacheDir" -> result.success(activity.cacheDir.absolutePath)

            // ---- PDF ----
            "pdfOpen" -> background(result) {
                val path = call.argument<String>("path")!!
                pdfs[path]?.let { return@background it.second.pageCount }
                val fd = ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY)
                val r = PdfRenderer(fd)
                pdfs[path] = Pair(fd, r)
                r.pageCount
            }
            "pdfPage" -> background(result) {
                val path = call.argument<String>("path")!!
                val index = call.argument<Int>("index")!!
                val width = (call.argument<Int>("width") ?: 1080).coerceIn(200, 2000)
                val r = pdfs[path]?.second ?: throw IllegalStateException("The PDF isn't open")
                r.openPage(index).use { page ->
                    val height = (width.toDouble() * page.height / page.width).toInt().coerceAtLeast(1)
                    val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    bmp.eraseColor(Color.WHITE)
                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val out = ByteArrayOutputStream()
                    bmp.compress(Bitmap.CompressFormat.JPEG, 88, out)
                    bmp.recycle()
                    out.toByteArray()
                }
            }
            "pdfClose" -> background(result) {
                pdfs.remove(call.argument<String>("path"))?.let { (fd, r) -> r.close(); fd.close() }
                null
            }

            // ---- Word (.docx) ----
            "docxText" -> background(result) { docxParagraphs(call.argument<String>("path")!!) }

            // ---- Anything else: another app on the phone ----
            "openExternal" -> {
                val file = File(call.argument<String>("path")!!)
                val uri = FileProvider.getUriForFile(activity, activity.packageName + ".files", file)
                val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, call.argument<String>("mime") ?: "*/*")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                try {
                    activity.startActivity(Intent.createChooser(intent, "Open with"))
                    result.success(true)
                } catch (e: ActivityNotFoundException) {
                    result.success(false)
                }
            }

            // ---- Voice messages ----
            "micPermission" -> {
                if (ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                    result.success(true)
                } else {
                    micResult = result
                    ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.RECORD_AUDIO), MIC_REQUEST)
                }
            }
            "recStart" -> {
                stopPlayer()
                releaseRecorder()
                val f = File(activity.cacheDir, "voice-${System.currentTimeMillis()}.m4a")
                val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(activity) else @Suppress("DEPRECATION") MediaRecorder()
                r.setAudioSource(MediaRecorder.AudioSource.MIC)
                r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                r.setAudioSamplingRate(44_100)
                r.setAudioEncodingBitRate(64_000)
                r.setOutputFile(f.absolutePath)
                r.prepare()
                r.start()
                recorder = r
                recordingFile = f
                recordingStarted = System.currentTimeMillis()
                result.success(f.absolutePath)
            }
            "recLevel" -> result.success(recorder?.maxAmplitude ?: 0)
            "recStop" -> {
                val f = recordingFile
                val ms = System.currentTimeMillis() - recordingStarted
                val ok = try { recorder?.stop(); true } catch (e: RuntimeException) { false } // too short to save
                releaseRecorder()
                if (ok && f != null && f.length() > 0) {
                    result.success(mapOf("path" to f.absolutePath, "durationMs" to ms))
                } else {
                    f?.delete()
                    result.success(null)
                }
            }
            "recCancel" -> {
                try { recorder?.stop() } catch (_: RuntimeException) {}
                releaseRecorder()
                recordingFile?.delete()
                result.success(null)
            }
            "play" -> {
                val path = call.argument<String>("path")!!
                if (playingPath == path && player != null) {
                    player!!.start()
                    result.success(true)
                    return
                }
                stopPlayer()
                val p = MediaPlayer()
                p.setDataSource(path)
                p.setOnCompletionListener {
                    channel.invokeMethod("playDone", path)
                    stopPlayer()
                }
                p.prepare()
                p.start()
                player = p
                playingPath = path
                result.success(true)
            }
            "pause" -> { player?.pause(); result.success(null) }
            "stopPlay" -> { stopPlayer(); result.success(null) }
            "position" -> result.success(if (player != null) player!!.currentPosition else -1)
            else -> result.notImplemented()
        }
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != MIC_REQUEST) return
        micResult?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        micResult = null
    }

    private fun stopPlayer() {
        try { player?.stop() } catch (_: IllegalStateException) {}
        player?.release()
        player = null
        playingPath = null
    }

    private fun releaseRecorder() {
        recorder?.release()
        recorder = null
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("media", e.message ?: "Couldn't read the file", null) }
            }
        }
    }

    /** Paragraphs of a .docx with a simple style: "h1", "h2", "list" or "p". Tables become one paragraph per row. */
    private fun docxParagraphs(path: String): List<Map<String, String>> {
        val out = ArrayList<Map<String, String>>()
        ZipFile(path).use { zip ->
            val entry = zip.getEntry("word/document.xml") ?: throw IllegalStateException("This isn't a Word document")
            zip.getInputStream(entry).use { input ->
                val xp = Xml.newPullParser()
                xp.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, false)
                xp.setInput(input, "UTF-8")
                val text = StringBuilder()
                var style = "p"
                var inText = false
                var cellBreak = false
                while (xp.next() != XmlPullParser.END_DOCUMENT) {
                    when (xp.eventType) {
                        XmlPullParser.START_TAG -> when (xp.name) {
                            "w:p" -> { text.setLength(0); style = "p" }
                            "w:pStyle" -> {
                                val v = (xp.getAttributeValue(null, "w:val") ?: "").lowercase()
                                style = when {
                                    v.startsWith("heading1") || v == "title" -> "h1"
                                    v.startsWith("heading") || v == "subtitle" -> "h2"
                                    v.contains("list") -> "list"
                                    else -> style
                                }
                            }
                            "w:numPr" -> if (style == "p") style = "list"
                            "w:t" -> inText = true
                            "w:tab" -> text.append('\t')
                            "w:br" -> text.append('\n')
                            "w:tc" -> cellBreak = true
                        }
                        XmlPullParser.TEXT -> if (inText) text.append(xp.text)
                        XmlPullParser.END_TAG -> when (xp.name) {
                            "w:t" -> inText = false
                            "w:p" -> {
                                val t = text.toString().trim()
                                if (t.isNotEmpty()) {
                                    if (cellBreak && out.isNotEmpty() && out.last()["style"] == "cell") {
                                        val prev = out.removeAt(out.size - 1)
                                        out.add(mapOf("text" to prev["text"] + "  ·  " + t, "style" to "cell"))
                                    } else {
                                        out.add(mapOf("text" to t, "style" to if (cellBreak) "cell" else style))
                                    }
                                }
                            }
                            "w:tr" -> { cellBreak = false; out.add(mapOf("text" to "", "style" to "rowEnd")) }
                        }
                    }
                }
            }
        }
        return out.filter { it["style"] != "rowEnd" }.map { if (it["style"] == "cell") mapOf("text" to it["text"]!!, "style" to "p") else it }
    }

    companion object {
        const val MIC_REQUEST = 4711
    }
}

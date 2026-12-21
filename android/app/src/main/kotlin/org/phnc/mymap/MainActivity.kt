package org.phnc.mymap

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.speech.RecognizerIntent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val SHARE_CHANNEL = "org.phnc.mymap/share_intent"
        private const val VOICE_CHANNEL = "org.phnc.mymap/voice_search"
        private const val CAMERA_CHANNEL = "org.phnc.mymap/camera"
        private const val REQ_VOICE_SEARCH = 4102
        private const val REQ_CAMERA_CAPTURE = 4103
    }

    private var shareChannel: MethodChannel? = null
    private var voiceChannel: MethodChannel? = null
    private var cameraChannel: MethodChannel? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingCameraResult: MethodChannel.Result? = null
    private var pendingCameraFile: File? = null
    private var pendingPayload: Map<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingPayload = extractSharePayload(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialShare") {
                result.success(pendingPayload)
                pendingPayload = null
            } else {
                result.notImplemented()
            }
        }

        voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CHANNEL)
        voiceChannel?.setMethodCallHandler { call, result ->
            if (call.method == "listen") {
                val locale = call.argument<String>("locale") ?: "th-TH"
                val prompt = call.argument<String>("prompt") ?: "พูดชื่อสถานที่ หมู่บ้าน หรือบ้านเลขที่..."
                startVoiceSearch(locale, prompt, result)
            } else {
                result.notImplemented()
            }
        }

        cameraChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CAMERA_CHANNEL)
        cameraChannel?.setMethodCallHandler { call, result ->
            if (call.method == "takePhoto") {
                startCameraCapture(result)
            } else {
                result.notImplemented()
            }
        }
    }

    private fun startCameraCapture(result: MethodChannel.Result) {
        pendingCameraResult?.success(null)
        pendingCameraResult = result
        try {
            val photoDir = File(filesDir, "pin_photos").apply { mkdirs() }
            val outFile = File(photoDir, "pin_${System.currentTimeMillis()}.jpg")
            pendingCameraFile = outFile
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", outFile)
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_CAMERA_CAPTURE)
        } catch (e: Exception) {
            pendingCameraResult = null
            pendingCameraFile = null
            result.error("CAMERA_UNAVAILABLE", "ไม่สามารถเปิดกล้องถ่ายรูปได้: ${e.message}", null)
        }
    }

    private fun compressPhotoInPlace(file: File, maxDim: Int = 1280) {
        try {
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, opts)
            val w = opts.outWidth
            val h = opts.outHeight
            if (w <= 0 || h <= 0) return
            var sample = 1
            while ((w / sample) > maxDim * 2 || (h / sample) > maxDim * 2) {
                sample *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
            val bmp = BitmapFactory.decodeFile(file.absolutePath, decodeOpts) ?: return
            val scale = minOf(1.0f, maxDim.toFloat() / maxOf(bmp.width, bmp.height).toFloat())
            val finalBmp = if (scale < 1.0f) {
                Bitmap.createScaledBitmap(
                    bmp,
                    (bmp.width * scale).toInt().coerceAtLeast(1),
                    (bmp.height * scale).toInt().coerceAtLeast(1),
                    true,
                ).also { if (it != bmp) bmp.recycle() }
            } else {
                bmp
            }
            FileOutputStream(file).use { out ->
                finalBmp.compress(Bitmap.CompressFormat.JPEG, 80, out)
            }
            finalBmp.recycle()
        } catch (_: Exception) {
            // Keep original captured file if compression fails
        }
    }

    private fun startVoiceSearch(locale: String, prompt: String, result: MethodChannel.Result) {
        pendingVoiceResult?.success(null)
        pendingVoiceResult = result

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
            putExtra(RecognizerIntent.EXTRA_ONLY_RETURN_LANGUAGE_PREFERENCE, false)
            putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 3000L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2000L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 2000L)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_VOICE_SEARCH)
        } catch (_: ActivityNotFoundException) {
            pendingVoiceResult = null
            result.error("UNAVAILABLE", "ไม่พบบริการรับรู้เสียงพูดบนเครื่องนี้", null)
        }
    }

    @Deprecated("Overrides FlutterActivity.onActivityResult for voice search & camera intents")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_VOICE_SEARCH) {
            val cb = pendingVoiceResult
            pendingVoiceResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                val best = matches?.firstOrNull()?.trim()
                cb?.success(if (best.isNullOrEmpty()) null else best)
            } else {
                cb?.success(null)
            }
            return
        }
        if (requestCode == REQ_CAMERA_CAPTURE) {
            val cb = pendingCameraResult
            val file = pendingCameraFile
            pendingCameraResult = null
            pendingCameraFile = null
            if (resultCode == Activity.RESULT_OK && file != null && file.exists() && file.length() > 0) {
                compressPhotoInPlace(file)
                cb?.success(file.absolutePath)
            } else {
                try { file?.delete() } catch (_: Exception) {}
                cb?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractSharePayload(intent) ?: return
        if (shareChannel != null) {
            shareChannel?.invokeMethod("onShareReceived", payload)
        } else {
            pendingPayload = payload
        }
    }

    private fun extractSharePayload(intent: Intent?): Map<String, String>? {
        if (intent == null) return null
        val action = intent.action ?: return null

        if (action == Intent.ACTION_SEND) {
            val mimeType = intent.type ?: ""
            if (mimeType.startsWith("text/plain")) {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
                if (!text.isNullOrEmpty()) {
                    return mapOf("type" to "text", "text" to text)
                }
            }
            val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (streamUri != null) {
                val copied = copyUriToCache(streamUri)
                if (copied != null) {
                    return mapOf("type" to "file", "path" to copied.absolutePath, "mime" to mimeType)
                }
            }
        } else if (action == Intent.ACTION_VIEW) {
            val dataUri = intent.data ?: return null
            val copied = copyUriToCache(dataUri)
            if (copied != null) {
                return mapOf("type" to "file", "path" to copied.absolutePath, "mime" to (intent.type ?: ""))
            }
        }
        return null
    }

    private fun copyUriToCache(uri: Uri): File? {
        return try {
            val fileName = resolveFileName(uri) ?: "shared_${System.currentTimeMillis()}"
            val outDir = File(cacheDir, "shared_imports").apply { mkdirs() }
            val outFile = File(outDir, fileName)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            outFile
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveFileName(uri: Uri): String? {
        if (uri.scheme == "content") {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) return cursor.getString(idx)
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }
}

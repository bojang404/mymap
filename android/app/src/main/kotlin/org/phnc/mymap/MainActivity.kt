package org.phnc.mymap

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.speech.RecognizerIntent
import android.view.WindowManager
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
        private const val PDF_CHANNEL = "org.phnc.mymap/pdf_report"
        private const val SCREEN_CHANNEL = "org.phnc.mymap/screen"
        private const val REQ_VOICE_SEARCH = 4102
        private const val REQ_CAMERA_CAPTURE = 4103
    }

    private var shareChannel: MethodChannel? = null
    private var voiceChannel: MethodChannel? = null
    private var cameraChannel: MethodChannel? = null
    private var pdfChannel: MethodChannel? = null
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
                val preferOffline = call.argument<Boolean>("preferOffline") ?: false
                startVoiceSearch(locale, prompt, preferOffline, result)
            } else {
                result.notImplemented()
            }
        }

        cameraChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CAMERA_CHANNEL)
        cameraChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "takePhoto" -> startCameraCapture(result)
                "stampWatermark" -> {
                    val path = call.argument<String>("path")
                    @Suppress("UNCHECKED_CAST")
                    val lines = call.argument<List<String>>("lines") ?: emptyList()
                    if (path.isNullOrEmpty() || lines.isEmpty()) {
                        result.success(false)
                    } else {
                        val ok = stampWatermarkInPlace(File(path), lines)
                        result.success(ok)
                    }
                }
                else -> result.notImplemented()
            }
        }

        pdfChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PDF_CHANNEL)
        pdfChannel?.setMethodCallHandler { call, result ->
            if (call.method == "generateFieldReportPdf") {
                val title = call.argument<String>("title") ?: "รายงานผลการลงพื้นที่ — MyMap"
                val dateText = call.argument<String>("dateText") ?: ""
                val summaryText = call.argument<String>("summaryText") ?: ""
                @Suppress("UNCHECKED_CAST")
                val rows = call.argument<List<Map<String, Any?>>>("rows") ?: emptyList()
                try {
                    val pdfPath = generateFieldReportPdfFile(title, dateText, summaryText, rows)
                    result.success(pdfPath)
                } catch (e: Exception) {
                    result.error("PDF_ERROR", "สร้างรายงาน PDF ไม่สำเร็จ: ${e.message}", null)
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SCREEN_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "setKeepScreenOn") {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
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

    private fun compressPhotoInPlace(file: File, maxWidth: Int = 640, jpegQuality: Int = 68) {
        try {
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, opts)
            val w = opts.outWidth
            val h = opts.outHeight
            if (w <= 0 || h <= 0) return
            var sample = 1
            while ((w / sample) > maxWidth * 2 && (h / sample) > maxWidth * 2) {
                sample *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
            val rawBmp = BitmapFactory.decodeFile(file.absolutePath, decodeOpts) ?: return
            val bmp = applyExifOrientation(file, rawBmp)
            val scale = if (bmp.width > maxWidth) maxWidth.toFloat() / bmp.width.toFloat() else 1.0f
            val finalBmp = if (scale < 1.0f) {
                Bitmap.createScaledBitmap(
                    bmp,
                    maxWidth,
                    (bmp.height * scale).toInt().coerceAtLeast(1),
                    true,
                ).also { if (it != bmp) bmp.recycle() }
            } else {
                bmp
            }
            FileOutputStream(file).use { out ->
                finalBmp.compress(Bitmap.CompressFormat.JPEG, jpegQuality, out)
            }
            finalBmp.recycle()
        } catch (_: Exception) {
            // Keep original captured file if compression fails
        }
    }

    private fun applyExifOrientation(file: File, src: Bitmap): Bitmap {
        return try {
            val exif = ExifInterface(file.absolutePath)
            val orientation = exif.getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
            val degrees = when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
            if (degrees == 0f) return src
            val matrix = Matrix().apply { postRotate(degrees) }
            val rotated = Bitmap.createBitmap(src, 0, 0, src.width, src.height, matrix, true)
            if (rotated != src) src.recycle()
            rotated
        } catch (_: Exception) {
            src
        }
    }

    /// Stamps clean Thai watermark lines (Date + Coordinates + HouseNo, NO time)
    /// onto the bottom-left of a JPEG photo in place.
    private fun stampWatermarkInPlace(file: File, lines: List<String>): Boolean {
        if (!file.exists() || lines.isEmpty()) return false
        return try {
            val rawSrc = BitmapFactory.decodeFile(file.absolutePath) ?: return false
            val src = applyExifOrientation(file, rawSrc)
            val mutable = src.copy(Bitmap.Config.ARGB_8888, true)
            if (mutable != src) src.recycle()

            val canvas = Canvas(mutable)
            val w = mutable.width.toFloat()
            val h = mutable.height.toFloat()
            val textSize = (minOf(w, h) * 0.036f).coerceIn(18f, 38f)
            val padX = textSize * 0.8f
            val padY = textSize * 0.6f
            val lineGap = textSize * 0.35f

            val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE
                this.textSize = textSize
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                setShadowLayer(3f, 1.5f, 1.5f, Color.argb(180, 0, 0, 0))
            }

            var maxLineW = 0f
            for (line in lines) {
                maxLineW = maxOf(maxLineW, textPaint.measureText(line))
            }
            val boxW = (maxLineW + padX * 2).coerceAtMost(w)
            val boxH = padY * 2 + lines.size * textSize + (lines.size - 1) * lineGap
            val top = (h - boxH).coerceAtLeast(0f)

            val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.argb(165, 10, 28, 28)
                style = Paint.Style.FILL
            }
            val accentPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.rgb(0, 180, 155)
                style = Paint.Style.FILL
            }
            canvas.drawRoundRect(RectF(0f, top, boxW, h), 14f, 14f, bgPaint)
            canvas.drawRect(0f, top, 8f, h, accentPaint)

            var y = top + padY + textSize * 0.85f
            for (line in lines) {
                canvas.drawText(line, padX + 4f, y, textPaint)
                y += textSize + lineGap
            }

            FileOutputStream(file).use { out ->
                mutable.compress(Bitmap.CompressFormat.JPEG, 68, out)
            }
            mutable.recycle()
            true
        } catch (_: Exception) {
            false
        }
    }

    /// Renders a multi-page A4 Thai PDF field report with summary & embedded photo thumbnails.
    private fun generateFieldReportPdfFile(
        title: String,
        dateText: String,
        summaryText: String,
        rows: List<Map<String, Any?>>,
    ): String {
        val pageW = 595
        val pageH = 842
        val margin = 32f
        val doc = PdfDocument()

        val headerBg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(0, 121, 107) }
        val titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 16f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val subHeaderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(230, 255, 255, 255)
            textSize = 10f
        }
        val summaryBg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(224, 242, 241) }
        val summaryPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(0, 77, 64)
            textSize = 10.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val cardBg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(250, 251, 252) }
        val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(218, 224, 230)
            style = Paint.Style.STROKE
            strokeWidth = 0.8f
        }
        val boldText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(25, 32, 40)
            textSize = 10.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val bodyText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(70, 80, 90)
            textSize = 9f
        }
        val visitedBadge = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(46, 125, 50) }
        val pendingBadge = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(21, 101, 192) }
        val badgeText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 8.5f
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val footerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.GRAY
            textSize = 8.5f
        }

        val itemsPerFirstPage = 9
        val itemsPerNextPage = 11
        val totalPages = if (rows.isEmpty()) 1 else {
            val rem = (rows.size - itemsPerFirstPage).coerceAtLeast(0)
            1 + ((rem + itemsPerNextPage - 1) / itemsPerNextPage)
        }

        var idx = 0
        for (pageNum in 1..totalPages) {
            val pageInfo = PdfDocument.PageInfo.Builder(pageW, pageH, pageNum).create()
            val page = doc.startPage(pageInfo)
            val canvas = page.canvas
            var y = margin

            if (pageNum == 1) {
                canvas.drawRoundRect(RectF(margin, y, pageW - margin, y + 54f), 8f, 8f, headerBg)
                canvas.drawText(title, margin + 14f, y + 24f, titlePaint)
                canvas.drawText("วันที่ออกรายงาน: $dateText  •  MyMap Offline", margin + 14f, y + 42f, subHeaderPaint)
                y += 62f

                canvas.drawRoundRect(RectF(margin, y, pageW - margin, y + 26f), 6f, 6f, summaryBg)
                canvas.drawText(summaryText, margin + 12f, y + 17f, summaryPaint)
                y += 36f
            } else {
                canvas.drawText("$title (ต่อ)", margin, y + 12f, boldText)
                y += 22f
            }

            val maxItems = if (pageNum == 1) itemsPerFirstPage else itemsPerNextPage
            var drawn = 0
            while (idx < rows.size && drawn < maxItems) {
                val row = rows[idx]
                val cardH = 62f
                val cardRect = RectF(margin, y, pageW - margin, y + cardH)
                canvas.drawRoundRect(cardRect, 6f, 6f, cardBg)
                canvas.drawRoundRect(cardRect, 6f, 6f, borderPaint)

                val photoPath = (row["photoPath"] as? String).orEmpty()
                val hasPhoto = photoPath.isNotEmpty() && File(photoPath).exists()
                val textRightLimit = if (hasPhoto) pageW - margin - 84f else pageW - margin - 10f

                val addr = "${idx + 1}. ${(row["address"] as? String).orEmpty()}"
                val status = (row["status"] as? String).orEmpty()
                val coords = (row["coords"] as? String).orEmpty()
                val assignee = (row["assignee"] as? String).orEmpty()
                val note = (row["note"] as? String).orEmpty()
                val rowDate = (row["date"] as? String).orEmpty()

                val clippedAddr = if (addr.length > 52) addr.substring(0, 52) + "…" else addr
                canvas.drawText(clippedAddr, margin + 10f, y + 17f, boldText)

                // Status badge
                val badgeW = 54f
                val bx = textRightLimit - badgeW
                val badgePaint = if (status == "เยี่ยมแล้ว") visitedBadge else pendingBadge
                canvas.drawRoundRect(RectF(bx, y + 6f, bx + badgeW, y + 21f), 4f, 4f, badgePaint)
                canvas.drawText(status, bx + 6f, y + 16.5f, badgeText)

                canvas.drawText("พิกัด: $coords  •  วันที่: $rowDate  •  ผู้รับผิดชอบ: $assignee", margin + 10f, y + 34f, bodyText)
                if (note.isNotEmpty()) {
                    val clippedNote = if (note.length > 68) note.substring(0, 68) + "…" else note
                    canvas.drawText("หมายเหตุ: $clippedNote", margin + 10f, y + 50f, bodyText)
                }

                if (hasPhoto) {
                    try {
                        val opts = BitmapFactory.Options().apply { inSampleSize = 4 }
                        val thumb = BitmapFactory.decodeFile(photoPath, opts)
                        if (thumb != null) {
                            val dst = Rect(
                                (pageW - margin - 74f).toInt(),
                                (y + 5f).toInt(),
                                (pageW - margin - 6f).toInt(),
                                (y + cardH - 5f).toInt(),
                            )
                            canvas.drawBitmap(thumb, null, dst, null)
                            thumb.recycle()
                        }
                    } catch (_: Exception) {}
                }

                y += cardH + 6f
                idx++
                drawn++
            }

            if (rows.isEmpty() && pageNum == 1) {
                canvas.drawText("ยังไม่มีรายการหมุดบ้านในชุดข้อมูลนี้", margin + 12f, y + 24f, bodyText)
            }

            canvas.drawText(
                "สร้างโดยแอป MyMap (org.phnc.mymap)  •  หน้า $pageNum / $totalPages",
                margin,
                pageH - 18f,
                footerPaint,
            )
            doc.finishPage(page)
        }

        val outDir = File(cacheDir, "reports").apply { mkdirs() }
        val outFile = File(outDir, "MyMap_Report_${System.currentTimeMillis()}.pdf")
        FileOutputStream(outFile).use { out -> doc.writeTo(out) }
        doc.close()
        return outFile.absolutePath
    }

    private fun startVoiceSearch(
        locale: String,
        prompt: String,
        preferOffline: Boolean,
        result: MethodChannel.Result,
    ) {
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
            if (preferOffline) {
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            }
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
            if (dataUri.scheme.equals("mymap", ignoreCase = true)) {
                return mapOf("type" to "setup", "uri" to dataUri.toString())
            }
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

package com.sajjil.sajjil

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.sajjil.sajjil/pdf_preview")
            .setMethodCallHandler { call, result ->
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_PATH", "PDF path is empty", null)
                    return@setMethodCallHandler
                }
                val file = File(path)
                if (!file.exists() || file.length() == 0L) {
                    result.error("NOT_FOUND", "PDF file missing or empty", null)
                    return@setMethodCallHandler
                }

                var pfd: ParcelFileDescriptor? = null
                var renderer: PdfRenderer? = null
                var page: PdfRenderer.Page? = null
                try {
                    pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                    renderer = PdfRenderer(pfd)
                    when (call.method) {
                        "getPageCount" -> {
                            result.success(renderer.pageCount)
                        }
                        "renderPage" -> {
                            val pageIndex = call.argument<Int>("page") ?: 0
                            val targetWidth = (call.argument<Int>("width") ?: 1080).coerceIn(360, 1600)
                            if (pageIndex < 0 || pageIndex >= renderer.pageCount) {
                                result.error("OUT_OF_BOUNDS", "Invalid page index", null)
                                return@setMethodCallHandler
                            }
                            page = renderer.openPage(pageIndex)
                            val ratio = page.height.toFloat() / page.width.coerceAtLeast(1).toFloat()
                            val w = targetWidth
                            val h = (w * ratio).toInt().coerceIn(300, 2200)
                            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                            val canvas = Canvas(bmp)
                            canvas.drawColor(Color.WHITE)
                            page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            val bos = ByteArrayOutputStream()
                            bmp.compress(Bitmap.CompressFormat.PNG, 92, bos)
                            bmp.recycle()
                            result.success(bos.toByteArray())
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Throwable) {
                    result.error("PDF_RENDER_ERR", e.message ?: "Failed to render PDF", null)
                } finally {
                    try { page?.close() } catch (_: Throwable) {}
                    try { renderer?.close() } catch (_: Throwable) {}
                    try { pfd?.close() } catch (_: Throwable) {}
                }
            }
    }
}

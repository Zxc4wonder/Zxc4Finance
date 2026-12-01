package app.recorder

import android.app.Activity
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.drawable.Icon
import android.media.ExifInterface
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/** A launcher-owned shortcut, independent of ledger photos and their recovery picker. */
class LauncherShortcutController(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "app.recorder/shortcut")
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    @Volatile private var closed = false

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun manager(): ShortcutManager? =
        if (Build.VERSION.SDK_INT >= 26) activity.getSystemService(ShortcutManager::class.java) else null

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (closed) {
            result.error("cancelled", "页面已关闭，请重新打开。", null)
            return
        }
        if (call.method !in listOf("getStatus", "pickImage", "pinIcon")) {
            result.notImplemented()
            return
        }
        if (pending != null && call.method != "getStatus") {
            result.error("busy", "正在处理图标，请稍候。", null)
            return
        }
        try {
            val shortcuts = manager()
            val supported = shortcuts?.isRequestPinShortcutSupported == true
            when (call.method) {
                "getStatus" -> result.success(mapOf(
                    "supported" to supported,
                ))
                "pickImage" -> {
                    if (!supported) {
                        result.error("unsupported", "当前系统或桌面不支持添加自定义快捷方式。", null)
                    } else {
                        pending = result
                        activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                        }, PICK_IMAGE)
                    }
                }
                "pinIcon" -> {
                    if (!supported) {
                        result.success("unsupported")
                        return
                    }
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.size !in 33..MAX_ICON_BYTES || !isPng(bytes)) {
                        result.error("image", "图标无效，请重新选择图片。", null)
                        return
                    }
                    pending = result
                    worker.execute {
                        try {
                            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                            require(bounds.outWidth == 512 && bounds.outHeight == 512)
                            val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size))
                            try {
                                if (!closed) publish(bitmap, result)
                            } finally {
                                bitmap.recycle()
                            }
                        } catch (_: Exception) {
                            fail(result, "image", "图标处理失败，请重新选择图片。")
                        } catch (_: OutOfMemoryError) {
                            fail(result, "image", "内存不足，请稍后重新选择图片。")
                        }
                    }
                }
            }
        } catch (_: Exception) {
            if (pending === result) pending = null
            result.error("shortcut", "无法打开图片选择器或读取桌面状态，请重试。", null)
        }
    }

    private fun publish(bitmap: Bitmap, result: MethodChannel.Result) {
        var updated = false
        try {
            val shortcuts = manager()
            if (shortcuts == null || !shortcuts.isRequestPinShortcutSupported) {
                succeed(result, "unsupported")
                return
            }
            val shortcut = ShortcutInfo.Builder(activity, SHORTCUT_ID)
                .setShortLabel(activity.getString(R.string.app_name))
                .setLongLabel(activity.getString(R.string.shortcut_open_app, activity.getString(R.string.app_name)))
                .setIcon(Icon.createWithBitmap(bitmap))
                .setIntent(Intent(activity, MainActivity::class.java).apply {
                    action = Intent.ACTION_MAIN
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                })
                .build()
            val exists = shortcuts.pinnedShortcuts.any { it.id == SHORTCUT_ID }
            if (exists) {
                updated = shortcuts.updateShortcuts(listOf(shortcut))
                if (!updated) {
                    fail(result, "shortcut", "图标更新暂未被接受，请稍后重试。")
                    return
                }
            }
            // Pinned shortcuts span all launchers. Always ask the current launcher
            // to pin the stable ID, even after updating a shortcut on another launcher.
            val accepted = shortcuts.requestPinShortcut(shortcut, null)
            if (accepted) {
                // requestPinShortcut only confirms that the launcher accepted the request.
                // No cancellation callback exists; never report "added" here.
                succeed(result, if (exists) "updated" else "requested")
            } else if (updated) {
                succeed(result, "updatedOnly")
            } else {
                fail(result, "shortcut", "桌面暂未接受图标请求，请稍后重试或检查桌面设置。")
            }
        } catch (_: Exception) {
            if (updated) {
                succeed(result, "updatedOnly")
            } else {
                fail(result, "shortcut", "无法提交桌面图标，请稍后重试。")
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_IMAGE) return false
        val result = pending ?: return true
        if (resultCode != Activity.RESULT_OK) {
            pending = null
            result.success(null)
            return true
        }
        val uri = data?.data
        if (uri == null) {
            pending = null
            result.error("image", "未能读取所选图片，请重新选择。", null)
            return true
        }
        worker.execute {
            try {
                val bytes = activity.contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(32 * 1024)
                    while (true) {
                        if (Thread.currentThread().isInterrupted) throw InterruptedException()
                        val count = input.read(buffer)
                        if (count < 0) break
                        require(output.size().toLong() + count <= MAX_SOURCE_BYTES) { "large" }
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                } ?: error("unreadable")
                val preview = preparePreview(bytes)
                activity.runOnUiThread {
                    if (!closed && pending === result) {
                        pending = null
                        result.success(preview)
                    }
                }
            } catch (_: Exception) {
                fail(result, "image", "无法读取图片。请选择不超过 32 MiB 的本地图片后重试。")
            } catch (_: OutOfMemoryError) {
                fail(result, "image", "图片处理内存不足，请选择较小的图片后重试。")
            }
        }
        return true
    }

    private fun fail(result: MethodChannel.Result, code: String, message: String) {
        activity.runOnUiThread {
            if (!closed && pending === result) {
                pending = null
                result.error(code, message, null)
            }
        }
    }

    private fun succeed(result: MethodChannel.Result, value: String) {
        activity.runOnUiThread {
            if (!closed && pending === result) {
                pending = null
                result.success(value)
            }
        }
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        pending?.error("cancelled", "图片选择已结束，请重新打开设置选择图片。", null)
        pending = null
        worker.shutdownNow()
    }

    companion object {
        private const val PICK_IMAGE = 8420
        private const val SHORTCUT_ID = "recorder.custom.home"
        private const val MAX_SOURCE_BYTES = 32L * 1024 * 1024
        private const val MAX_ICON_BYTES = 2 * 1024 * 1024
        private val PNG_HEADER = byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a)

        private fun isPng(bytes: ByteArray) = bytes.size >= PNG_HEADER.size &&
            PNG_HEADER.indices.all { bytes[it] == PNG_HEADER[it] }

        /** Return only small, oriented pixels; never retain the source or its EXIF metadata. */
        private fun preparePreview(bytes: ByteArray): ByteArray {
            var bitmap = if (Build.VERSION.SDK_INT >= 28) {
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes))) { decoder, info, _ ->
                    val width = info.size.width
                    val height = info.size.height
                    require(width in 1..65536 && height in 1..65536)
                    val scale = minOf(1.0, 1024.0 / max(width, height))
                    decoder.setTargetSize(max(1, (width * scale).roundToInt()), max(1, (height * scale).roundToInt()))
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                }
            } else {
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                require(options.outWidth in 1..65536 && options.outHeight in 1..65536)
                options.inJustDecodeBounds = false
                options.inPreferredConfig = Bitmap.Config.ARGB_8888
                options.inSampleSize = 1
                while (max(options.outWidth, options.outHeight) / options.inSampleSize > 2048) {
                    options.inSampleSize *= 2
                }
                val decoded = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options))
                val orientation = try {
                    ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                        ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                } catch (_: Exception) { ExifInterface.ORIENTATION_NORMAL }
                val matrix = Matrix().apply {
                    when (orientation) {
                        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
                        ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
                        ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
                        ExifInterface.ORIENTATION_TRANSPOSE -> { setRotate(90f); postScale(-1f, 1f) }
                        ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
                        ExifInterface.ORIENTATION_TRANSVERSE -> { setRotate(-90f); postScale(-1f, 1f) }
                        ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(-90f)
                    }
                }
                try {
                    Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
                        .also { if (it !== decoded) decoded.recycle() }
                } catch (error: Throwable) {
                    decoded.recycle()
                    throw error
                }
            }
            try {
                val scale = minOf(1.0, 1024.0 / max(bitmap.width, bitmap.height))
                if (scale < 1.0) {
                    val smaller = Bitmap.createScaledBitmap(bitmap,
                        max(1, (bitmap.width * scale).roundToInt()),
                        max(1, (bitmap.height * scale).roundToInt()), true)
                    if (smaller !== bitmap) bitmap.recycle()
                    bitmap = smaller
                }
                return ByteArrayOutputStream().use { output ->
                    check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output))
                    output.toByteArray()
                }
            } finally {
                bitmap.recycle()
            }
        }
    }
}

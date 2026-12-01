package app.recorder

import android.app.Activity
import android.content.Intent
import android.content.ClipData
import android.provider.DocumentsContract
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var source: File? = null
    private val writer = Executors.newSingleThreadExecutor()
    private var launcherShortcuts: LauncherShortcutController? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        launcherShortcuts?.close()
        launcherShortcuts = LauncherShortcutController(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.recorder/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVersion" -> try {
                        result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    } catch (_: Exception) {
                        result.error("version", "无法读取应用版本。", null)
                    }
                    "getAppearance" -> try {
                        val prefs = getSharedPreferences("appearance", MODE_PRIVATE)
                        result.success(mapOf("palette" to prefs.getString("palette", null),
                            "mode" to prefs.getString("mode", null)))
                    } catch (_: Exception) {
                        result.error("appearance", "无法读取外观设置。", null)
                    }
                    "setAppearance" -> {
                        val palette = call.argument<String>("palette")
                        val mode = call.argument<String>("mode")
                        if (palette !in setOf("mist", "mauve", "forest", "graphite") ||
                            mode !in setOf("system", "light", "dark")) {
                            result.error("appearance", "外观设置无效。", null)
                        } else {
                            writer.execute {
                                val saved = try {
                                    getSharedPreferences("appearance", MODE_PRIVATE).edit()
                                        .putString("palette", palette).putString("mode", mode).commit()
                                } catch (_: Exception) {
                                    false
                                }
                                runOnUiThread {
                                    if (saved) result.success(null)
                                    else result.error("appearance", "外观未保存，请重试。", null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.recorder/files")
            .setMethodCallHandler { call, result ->
                if (call.method !in listOf("saveMigrationDirectory", "saveArchive", "shareDocument", "saveDocument")) {
                    result.notImplemented()
                } else if (pending != null) {
                    result.error("busy", "正在处理上一份文件，请稍候。", null)
                } else if (call.method == "shareDocument" || call.method == "saveDocument") {
                    val bytes = call.argument<ByteArray>("bytes")
                    val name = call.argument<String>("name") ?: ""
                    val mime = call.argument<String>("mimeType") ?: ""
                    if (bytes == null || bytes.size !in 1..DocumentShareFiles.MAX_BYTES ||
                        !DocumentShareFiles.validName(name, mime)) {
                        result.error("document", "导出文件无效，请重新生成。", null)
                    } else {
                        pending = result
                        val share = call.method == "shareDocument"
                        writer.execute {
                            var file: File? = null
                            try {
                                val ready = DocumentShareFiles.write(cacheDir, bytes, name, mime, share)
                                file = ready
                                runOnUiThread {
                                    try {
                                        if (share) {
                                            val uri = FileProvider.getUriForFile(this, "$packageName.sharing", ready)
                                            val clip = ClipData.newUri(contentResolver, "Meconomics 阅读资料", uri)
                                            val send = Intent(Intent.ACTION_SEND).apply {
                                                type = mime
                                                putExtra(Intent.EXTRA_STREAM, uri)
                                                clipData = clip
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                            startActivity(Intent.createChooser(send, "分享阅读资料").apply {
                                                clipData = clip
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            })
                                            pending = null
                                            result.success(true)
                                        } else {
                                            source = ready
                                            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                                addCategory(Intent.CATEGORY_OPENABLE)
                                                type = mime
                                                putExtra(Intent.EXTRA_TITLE, name)
                                            }, 8414)
                                        }
                                    } catch (_: Exception) {
                                        ready.parentFile?.deleteRecursively()
                                        source = null
                                        pending = null
                                        result.error("document", if (share) "无法打开系统分享面板，可改用保存文件。" else "无法打开文件保存位置，请重试。", null)
                                    }
                                }
                            } catch (_: Exception) {
                                file?.parentFile?.deleteRecursively()
                                runOnUiThread {
                                    pending = null
                                    result.error("document", "导出临时文件生成失败，可能空间不足或临时文件过多；请稍后重试。原始记录未修改。", null)
                                }
                            }
                        }
                    }
                } else if (call.method == "saveMigrationDirectory") {
                    try {
                        val dir = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                        val archiveRoot = File(getDatabasePath("recorder.sqlite").parentFile,
                            "recorder-migration-backup").canonicalFile
                        require(dir.parentFile == archiveRoot && dir.name.matches(Regex("[a-f0-9]{64}")) && dir.isDirectory)
                        source = dir
                        pending = result
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), 8415)
                    } catch (_: Exception) {
                        source = null
                        pending = null
                        result.error("archive", "无法打开升级备份文件夹。", null)
                    }
                } else if (call.method == "saveArchive") {
                    try {
                        val path = call.argument<String>("path") ?: error("缺少备份文件")
                        val file = File(path).canonicalFile
                        val privateRoot = File(applicationInfo.dataDir).canonicalPath + File.separator
                        require(file.path.startsWith(privateRoot) && file.isFile)
                        require(file.length() in 1..(512L * 1024 * 1024))
                        source = file
                        pending = result
                        startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/zip"
                            putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "Meconomics-backup.zip")
                        }, 8412)
                    } catch (_: Exception) {
                        pending = null
                        source = null
                        result.error("export", "无法打开备份保存位置，请重试。", null)
                    }
                }
            }
    }

    @Deprecated("Android activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (launcherShortcuts?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode !in listOf(8412, 8414, 8415)) return
        val result = pending ?: return
        val file = source
        val uri = data?.data
        val savingDocument = requestCode == 8414
        if (resultCode != Activity.RESULT_OK || uri == null || file == null) {
            if (savingDocument) file?.parentFile?.deleteRecursively()
            pending = null
            source = null
            result.success(false)
            return
        }
        writer.execute {
            try {
                if (requestCode == 8415) {
                    MigrationDirectory.export(contentResolver, uri, file)
                } else if (savingDocument) {
                    DocumentShareFiles.save(file,
                        openOutput = { contentResolver.openOutputStream(uri, "wt") },
                        removePartial = { DocumentsContract.deleteDocument(contentResolver, uri); Unit })
                } else {
                    contentResolver.openOutputStream(uri, "wt").use { output ->
                        requireNotNull(output)
                        file.inputStream().use { input -> input.copyTo(output, 64 * 1024) }
                        output.flush()
                    }
                }
                runOnUiThread {
                    pending = null
                    source = null
                    result.success(true)
                }
            } catch (_: Exception) {
                // The selected destination may contain a partial copy. Never
                // report success or remove the source ledger/original photos.
                runOnUiThread {
                    pending = null
                    source = null
                    result.error("write", if (savingDocument) "资料未完整保存，请重试；若目标位置留有未完成文件，请删除。" else "备份未完整保存，请删除目标处的未完成文件并重试。", null)
                }
            } finally {
                if (savingDocument) file.parentFile?.deleteRecursively()
            }
        }
    }
    override fun onDestroy() {
        launcherShortcuts?.close()
        launcherShortcuts = null
        super.onDestroy()
    }
}

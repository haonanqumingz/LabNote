package org.labnote.labnote

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {
    private val requestCode = 27841
    private var pending: MethodChannel.Result? = null
    private var export: File? = null
    private var replacing = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.labnote/clipboard")
            .setMethodCallHandler { call, result ->
                if (call.method != "image") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val clip = getSystemService(android.content.ClipboardManager::class.java).primaryClip
                val source = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
                if (source == null || source.scheme != "content") {
                    result.success(null)
                    return@setMethodCallHandler
                }
                Thread {
                    var temp: File? = null
                    try {
                        val ext = when (contentResolver.getType(source)) {
                            "image/png" -> ".png"
                            "image/jpeg" -> ".jpg"
                            "image/webp" -> ".webp"
                            "image/gif" -> ".gif"
                            "image/heic" -> ".heic"
                            "image/heif" -> ".heif"
                            else -> throw IOException()
                        }
                        val file = File.createTempFile("labnote-paste-", ext, cacheDir)
                        temp = file
                        contentResolver.openInputStream(source)?.use { input ->
                            file.outputStream().use { output -> input.copyTo(output) }
                        } ?: throw IOException()
                        runOnUiThread { result.success(file.absolutePath) }
                    } catch (_: Exception) {
                        temp?.delete()
                        runOnUiThread { result.error("clipboard", "无法读取图片，请使用添加照片。", null) }
                    }
                }.start()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.labnote/update")
            .setMethodCallHandler { call, result ->
                if (call.method == "install") requestUpdate(call.arguments as? String, result)
                else result.notImplemented()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.labnote/backup")
            .setMethodCallHandler { call, result ->
                if (pending != null) {
                    result.error("busy", "请先完成当前文件选择。", null)
                    return@setMethodCallHandler
                }
                try {
                    val file = when (call.method) {
                        "save", "saveReport", "replaceReport" -> File(call.arguments as String).canonicalFile.also {
                            require(it.path.startsWith(cacheDir.canonicalPath + File.separator)
                                    && it.isFile)
                            if (call.method == "save") {
                                require(it.extension == "labnote")
                            } else {
                                require(it.extension == "html" || it.extension == "csv")
                            }
                        }
                        "open" -> null
                        else -> {
                            result.notImplemented()
                            return@setMethodCallHandler
                        }
                    }
                    val replace = call.method == "replaceReport"
                    val intent = if (replace) {
                        Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    } else if (file == null) {
                        Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
                    } else {
                        val type = when (file.extension) {
                            "html" -> "text/html"
                            "csv" -> "text/csv"
                            else -> "application/octet-stream"
                        }
                        Intent(Intent.ACTION_CREATE_DOCUMENT).setType(type)
                            .putExtra(Intent.EXTRA_TITLE, file.name)
                    }
                    export = file
                    replacing = replace
                    pending = result
                    startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE), requestCode)
                } catch (e: Exception) {
                    pending = null
                    export = null
                    result.error("picker", "无法打开系统文件选择器。", null)
                }
            }
    }

    @Deprecated("FlutterActivity dispatches plugin results here")
    override fun onActivityResult(request: Int, code: Int, intent: Intent?) {
        if (request != requestCode) {
            super.onActivityResult(request, code, intent)
            return
        }
        val result = pending ?: return
        val file = export
        val replace = replacing
        replacing = false
        pending = null
        export = null
        val uri = intent?.data
        if (code != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        if (replace && file != null) {
            confirmReplacement(file, uri, result)
            return
        }
        // Only transfer the document the user selected, without storage permissions.
        Thread {
            var temporary: File? = null
            try {
                require(uri.scheme == "content")
                val path = if (file != null) {
                    val output = contentResolver.openOutputStream(uri, "wt") ?: throw IOException()
                    output.use { out -> file.inputStream().use { it.copyTo(out) } }
                    file.name
                } else {
                    val copy = File.createTempFile("labnote-import-", ".labnote", cacheDir)
                    temporary = copy
                    val input = contentResolver.openInputStream(uri) ?: throw IOException()
                    input.use { stream -> copy.outputStream().use { stream.copyTo(it) } }
                    copy.absolutePath
                }
                runOnUiThread { result.success(path) }
            } catch (e: Exception) {
                temporary?.delete()
                runOnUiThread { result.error("document", "请检查所选文件、目录权限及剩余空间。", null) }
            }
        }.start()
    }

    private fun confirmReplacement(file: File, uri: Uri, result: MethodChannel.Result) {
        val name = try {
            require(uri.scheme == "content")
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (_: Exception) { null }
        if (name == null || !name.endsWith("." + file.extension, ignoreCase = true)) {
            result.error("document", "请选取已有的 .${file.extension} 文件。", null)
            return
        }
        AlertDialog.Builder(this)
            .setTitle("覆盖已有文件？")
            .setMessage("将用 ${file.name} 的内容替换「$name」。文件中手动修改的内容也会被替换。")
            .setOnCancelListener { result.success(null) }
            .setNegativeButton("取消") { _, _ -> result.success(null) }
            .setPositiveButton("确认覆盖") { _, _ ->
                Thread {
                    val error = replaceDocument(uri, file)
                    runOnUiThread {
                        if (error == null) result.success(name)
                        else result.error("document", error, null)
                    }
                }.start()
            }.show()
    }

    // Document providers need not expose a filesystem path or an atomic rename.
    private fun replaceDocument(uri: Uri, file: File): String? {
        var started = false
        fun write(source: File) {
            val output = contentResolver.openOutputStream(uri, "wt") ?: throw IOException()
            started = true
            output.use { out ->
                source.inputStream().use { input ->
                    if (input.copyTo(out) != source.length()) throw IOException()
                }
            }
            // Some providers defer errors until close. Check the stored length
            // before discarding the local recovery copy.
            val stored = contentResolver.openAssetFileDescriptor(uri, "r") ?: throw IOException()
            stored.use { if (it.length >= 0 && it.length != source.length()) throw IOException() }
        }
        var keep = false
        val original = try {
            File.createTempFile("labnote-original-", "." + file.extension, filesDir)
        } catch (_: IOException) { return "空间不足，未覆盖文件。" }
        try {
            val input = contentResolver.openInputStream(uri) ?: throw IOException()
            input.use { src -> original.outputStream().use { src.copyTo(it) } }
            try {
                write(file)
            } catch (_: Exception) {
                if (!started) return "无法写入，请检查所选文件的权限。"
                try {
                    write(original)
                } catch (_: Exception) {
                    keep = true
                    return "覆盖失败，无法确认恢复结果。原件副本保存在应用目录 ${original.name}，请勿卸载应用。"
                }
                return "覆盖失败，已还原原文件。请检查剩余空间。"
            }
            return null
        } catch (_: Exception) {
            return "无法读取原文件，已取消覆盖。"
        } finally {
            if (!keep) original.delete()
        }
    }
}

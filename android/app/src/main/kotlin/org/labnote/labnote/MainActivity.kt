package org.labnote.labnote

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {
    private val requestCode = 27841
    private var pending: MethodChannel.Result? = null
    private var export: File? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                        "save", "saveReport" -> File(call.arguments as String).canonicalFile.also {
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
                    val intent = if (file == null) {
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
        pending = null
        export = null
        val uri = intent?.data
        if (code != Activity.RESULT_OK || uri == null) {
            result.success(null)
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
}

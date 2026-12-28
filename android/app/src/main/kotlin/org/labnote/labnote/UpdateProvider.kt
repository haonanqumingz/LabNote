package org.labnote.labnote

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateProvider : FileProvider()

@Suppress("DEPRECATION")
private fun PackageInfo.signers() = if (Build.VERSION.SDK_INT >= 28) {
    signingInfo?.apkContentsSigners
} else signatures

@Suppress("DEPRECATION")
private fun PackageInfo.code() =
    if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()

@Suppress("DEPRECATION")
fun Activity.requestUpdate(path: String?, result: MethodChannel.Result) {
    Thread {
        val uri = try {
            val file = File(requireNotNull(path)).canonicalFile
            require(file.parentFile == File(cacheDir, "labnote-updates").canonicalFile && file.isFile)
            val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                        else PackageManager.GET_SIGNATURES
            val installed = packageManager.getPackageInfo(packageName, flags)
            val apk = requireNotNull(packageManager.getPackageArchiveInfo(file.path, flags))
            require(apk.packageName == packageName && apk.code() > installed.code())
            require(file.name == "LabNote-${apk.versionName}-Android.apk")
            val keys = requireNotNull(installed.signers()).toSet()
            require(keys.isNotEmpty() && apk.signers()?.toSet() == keys)
            FileProvider.getUriForFile(this, "$packageName.update", file)
        } catch (_: Exception) {
            runOnUiThread { result.error("invalid", "应用签名、包名或版本不匹配。请保留旧版，不要卸载。", null) }
            return@Thread
        }
        runOnUiThread {
            try {
                val needsPermission = Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()
                val intent = if (needsPermission) {
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                } else {
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                startActivity(intent)
                result.success(needsPermission)
            } catch (_: Exception) {
                result.error("installer", "无法打开系统安装界面，可通过浏览器下载新版覆盖安装。", null)
            }
        }
    }.start()
}

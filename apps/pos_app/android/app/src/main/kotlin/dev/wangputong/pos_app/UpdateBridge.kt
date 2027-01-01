package dev.wangputong.pos_app

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

/// `wangputong/android_update` 的薄 Kotlin 桥：设备 ABI、网络状态、安装权限、
/// 版本号、APK 签名指纹与 PackageInstaller Session 安装入口。
class UpdateBridge(
    private val context: Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {
    private val installer = UpdateInstaller(context, channel)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getDeviceAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "getNetworkStatus" -> result.success(networkStatus())
                "getInstallPermissionStatus" -> result.success(canRequestPackageInstalls())
                "openInstallPermissionSettings" -> result.success(openInstallPermissionSettings())
                "getApkVersionCode" -> result.success(getApkVersionCode(call.argument<String>("path")))
                "getApkSignerSha256" -> result.success(getApkSignerSha256(call.argument<String>("path")))
                "getCurrentVersionCode" -> result.success(getCurrentVersionCode())
                "installApk" -> installer.install(call.argument<String>("path"), result)
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("UPDATE_BRIDGE_ERROR", error.message, null)
        }
    }

    fun dispose() {
        installer.dispose()
        channel.setMethodCallHandler(null)
    }

    private fun networkStatus(): Map<String, Any> {
        val connectivityManager =
            context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val activeNetwork = connectivityManager.activeNetwork
        val capabilities =
            if (activeNetwork == null) null else connectivityManager.getNetworkCapabilities(activeNetwork)
        return mapOf(
            "connected" to (activeNetwork != null),
            "isWifi" to (capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true),
            "isMetered" to (capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) != true),
        )
    }

    private fun canRequestPackageInstalls(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return true
        }
        return context.packageManager.canRequestPackageInstalls()
    }

    private fun openInstallPermissionSettings(): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}"),
            )
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (error: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun getApkVersionCode(path: String?): Long {
        if (path.isNullOrBlank()) {
            return -1
        }
        return try {
            val packageInfo = context.packageManager.getPackageArchiveInfo(path, 0) ?: return -1
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageInfo.longVersionCode
            } else {
                packageInfo.versionCode.toLong()
            }
        } catch (error: Exception) {
            -1
        }
    }

    @Suppress("DEPRECATION")
    private fun getCurrentVersionCode(): Long {
        return try {
            val packageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageInfo.longVersionCode
            } else {
                packageInfo.versionCode.toLong()
            }
        } catch (error: Exception) {
            -1
        }
    }

    @Suppress("DEPRECATION")
    private fun getApkSignerSha256(path: String?): String? {
        if (path.isNullOrBlank()) {
            return null
        }
        return try {
            val packageManager = context.packageManager
            val packageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageArchiveInfo(path, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                packageManager.getPackageArchiveInfo(path, PackageManager.GET_SIGNATURES)
            } ?: return null
            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageInfo.signingInfo?.apkContentsSigners
            } else {
                packageInfo.signatures
            }
            val certificate = signatures?.firstOrNull() ?: return null
            val digest = MessageDigest.getInstance("SHA-256").digest(certificate.toByteArray())
            digest.joinToString("") { "%02x".format(it.toInt() and 0xff) }
        } catch (error: Exception) {
            null
        }
    }
}

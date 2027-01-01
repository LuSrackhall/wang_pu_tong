package dev.wangputong.pos_app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// PackageInstaller Session 安装流程与结果广播接收（BR-015 / AC-013）。
///
/// 安装结果通过 MethodChannel 的 `onInstallResult` 回调推给 Dart：
/// status 为 success / failure / canceled / pending_user_action 之一。
class UpdateInstaller(
    private val context: Context,
    private val channel: MethodChannel,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var receiver: BroadcastReceiver? = null

    fun install(apkPath: String?, result: MethodChannel.Result) {
        val path = apkPath?.trim().orEmpty()
        if (path.isEmpty()) {
            result.error("INVALID_ARGUMENT", "apk path is required", null)
            return
        }
        val apk = File(path)
        if (!apk.isFile) {
            result.error("INVALID_ARGUMENT", "apk file not found: $path", null)
            return
        }
        try {
            registerReceiverIfNeeded()
            val packageInstaller = context.packageManager.packageInstaller
            val params = PackageInstaller.SessionParams(
                PackageInstaller.SessionParams.MODE_FULL_INSTALL,
            ).apply {
                setAppPackageName(context.packageName)
            }
            val sessionId = packageInstaller.createSession(params)
            val session = packageInstaller.openSession(sessionId)
            try {
                session.openWrite("base.apk", 0, apk.length()).use { output ->
                    apk.inputStream().use { input -> input.copyTo(output) }
                    output.flush()
                    (output as? java.io.FileOutputStream)?.fd?.sync()
                }
                val callbackIntent = Intent(ACTION_SESSION_STATUS).setPackage(context.packageName)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        PendingIntent.FLAG_MUTABLE
                    } else {
                        0
                    })
                val pendingIntent = PendingIntent.getBroadcast(context, sessionId, callbackIntent, flags)
                session.commit(pendingIntent.intentSender)
                result.success(mapOf("status" to "submitted"))
            } finally {
                session.close()
            }
        } catch (error: Exception) {
            result.error("INSTALL_FAILED", error.message, null)
        }
    }

    fun dispose() {
        val current = receiver ?: return
        receiver = null
        try {
            context.unregisterReceiver(current)
        } catch (_: IllegalArgumentException) {
        }
    }

    private fun registerReceiverIfNeeded() {
        if (receiver != null) {
            return
        }
        val newReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                handleStatus(intent)
            }
        }
        val filter = IntentFilter(ACTION_SESSION_STATUS)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(newReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(newReceiver, filter)
        }
        receiver = newReceiver
    }

    private fun handleStatus(intent: Intent?) {
        if (intent == null) {
            return
        }
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val rawMessage = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE).orEmpty()
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirmIntent = intent.getParcelableExtra<Intent>(PackageInstaller.EXTRA_INTENT)
                if (confirmIntent != null) {
                    confirmIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    try {
                        context.startActivity(confirmIntent)
                    } catch (_: Exception) {
                    }
                }
                emit("pending_user_action", rawMessage)
            }
            PackageInstaller.STATUS_SUCCESS -> emit("success", rawMessage)
            PackageInstaller.STATUS_FAILURE_ABORTED -> emit("canceled", rawMessage)
            else -> emit("failure", failureMessage(status, rawMessage))
        }
    }

    private fun failureMessage(status: Int, message: String): String {
        val signatureConflict = status == PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ||
            message.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE")
        if (!signatureConflict) {
            return message
        }
        return if (message.contains("signature_conflict")) message else "$message signature_conflict"
    }

    private fun emit(status: String, message: String) {
        mainHandler.post {
            channel.invokeMethod(
                "onInstallResult",
                mapOf(
                    "status" to status,
                    "message" to message,
                    "signatureConflict" to message.contains("signature_conflict"),
                ),
            )
        }
    }

    companion object {
        const val ACTION_SESSION_STATUS = "dev.wangputong.pos_app.UPDATE_INSTALL_STATUS"
    }
}

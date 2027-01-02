package dev.wangputong.pos_app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveContent: ByteArray? = null
    private var updateBridge: UpdateBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BACKUP_SAF_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveExport" -> startSaveExport(
                        call.argument<String>("suggestedName"),
                        call.argument<String>("content"),
                        result,
                    )
                    "readExportUri" -> readExportUri(
                        call.argument<String>("uri"),
                        result,
                    )
                    "cacheExportUri" -> cacheExportUri(
                        call.argument<String>("uri"),
                        call.argument<String>("suggestedName"),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
        val updateChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATE_CHANNEL,
        )
        val bridge = UpdateBridge(this, updateChannel)
        updateChannel.setMethodCallHandler(bridge)
        updateBridge = bridge
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updateBridge?.dispose()
        updateBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun startSaveExport(
        suggestedName: String?,
        content: String?,
        result: MethodChannel.Result,
    ) {
        if (suggestedName.isNullOrEmpty() || content == null) {
            result.error("INVALID_ARGUMENT", "suggestedName and content are required", null)
            return
        }
        if (pendingSaveResult != null) {
            result.error("BUSY", "a save export request is already in progress", null)
            return
        }
        pendingSaveResult = result
        pendingSaveContent = content.toByteArray(Charsets.UTF_8)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, suggestedName)
        }
        try {
            startActivityForResult(intent, REQUEST_CREATE_DOCUMENT)
        } catch (error: Exception) {
            pendingSaveResult = null
            pendingSaveContent = null
            result.error("SAF_UNAVAILABLE", error.message, null)
        }
    }

    private fun readExportUri(uriText: String?, result: MethodChannel.Result) {
        if (uriText.isNullOrEmpty()) {
            result.error("INVALID_ARGUMENT", "uri is required", null)
            return
        }
        try {
            val stream = contentResolver.openInputStream(Uri.parse(uriText))
            if (stream == null) {
                result.error("SAF_READ_FAILED", "cannot open input stream", null)
                return
            }
            val content = stream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            result.success(content)
        } catch (error: Exception) {
            result.error("SAF_READ_FAILED", error.message, null)
        }
    }

    private fun cacheExportUri(
        uriText: String?,
        suggestedName: String?,
        result: MethodChannel.Result,
    ) {
        if (uriText.isNullOrEmpty()) {
            result.error("INVALID_ARGUMENT", "uri is required", null)
            return
        }
        try {
            val stream = contentResolver.openInputStream(Uri.parse(uriText))
            if (stream == null) {
                result.error("SAF_CACHE_FAILED", "cannot open input stream", null)
                return
            }
            val directory = File(cacheDir, "saf_shared")
            if (!directory.exists() && !directory.mkdirs()) {
                result.error("SAF_CACHE_FAILED", "cannot create cache directory", null)
                return
            }
            val target = File(directory, sanitizeSuggestedName(suggestedName))
            stream.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
            result.success(target.absolutePath)
        } catch (error: Exception) {
            result.error("SAF_CACHE_FAILED", error.message, null)
        }
    }

    private fun sanitizeSuggestedName(suggestedName: String?): String {
        val baseName = suggestedName
            ?.trim()
            .orEmpty()
            .substringAfterLast('/')
            .substringAfterLast('\\')
        if (baseName.isBlank() || baseName == "." || baseName == "..") {
            return "backup.wptbak"
        }
        return baseName
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CREATE_DOCUMENT) {
            return
        }
        val result = pendingSaveResult ?: return
        val content = pendingSaveContent
        pendingSaveResult = null
        pendingSaveContent = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return
        }
        val uri = data?.data
        if (uri == null) {
            result.success(null)
            return
        }
        try {
            val stream = contentResolver.openOutputStream(uri)
            if (stream == null) {
                result.error("SAF_WRITE_FAILED", "cannot open output stream", null)
                return
            }
            stream.use { it.write(content ?: ByteArray(0)) }
            result.success(uri.toString())
        } catch (error: Exception) {
            result.error("SAF_WRITE_FAILED", error.message, null)
        }
    }

    companion object {
        private const val BACKUP_SAF_CHANNEL = "wangputong/backup_saf"
        private const val UPDATE_CHANNEL = "wangputong/android_update"
        private const val REQUEST_CREATE_DOCUMENT = 41021
    }
}

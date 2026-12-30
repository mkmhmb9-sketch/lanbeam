package com.lanbeam.lanbeam_mobile

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.view.WindowManager
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.lanbeam.lanbeam_mobile/native"
        private const val COPY_BUFFER_SIZE = 256 * 1024
        private const val STALE_CACHE_MS = 60L * 60L * 1000L // 1 hour
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var methodChannel: MethodChannel? = null

    @Volatile
    private var pendingShare: Map<String, Any>? = null

    @Volatile
    private var shareConsumerReady: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ioExecutor.execute { cleanupStaleShareCache() }
        handleShareIntentAsync(intent, deliverLive = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntentAsync(intent, deliverLive = true)
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumePendingShare" -> {
                    shareConsumerReady = true
                    val data = pendingShare
                    pendingShare = null
                    result.success(data)
                }

                "saveToPublicDownloads" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val fileName = call.argument<String>("fileName") ?: "file"
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (sourcePath.isNullOrEmpty()) {
                        result.error("INVALID_ARG", "sourcePath is required", null)
                        return@setMethodCallHandler
                    }
                    // Run all MediaStore file I/O off the Android Main UI Thread to prevent ANRs
                    ioExecutor.execute {
                        try {
                            val saved = saveFileToPublicStorage(File(sourcePath), fileName, mimeType)
                            mainHandler.post { result.success(saved) }
                        } catch (e: Exception) {
                            mainHandler.post { result.error("SAVE_FAILED", e.message, null) }
                        }
                    }
                }

                "openFile" -> {
                    val uriOrPath = call.argument<String>("uriOrPath")
                    val mimeType = call.argument<String>("mimeType") ?: "*/*"
                    if (uriOrPath.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(openDownloadedFile(uriOrPath, mimeType))
                }

                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(openExternalUrl(url))
                }

                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    mainHandler.post {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }

                "deleteCacheFile" -> {
                    val path = call.argument<String>("path")
                    if (!path.isNullOrEmpty()) {
                        ioExecutor.execute {
                            try {
                                val shareDir = File(cacheDir, "shared_intake").canonicalPath
                                val target = File(path)
                                if (target.canonicalPath.startsWith(shareDir) && target.exists()) {
                                    target.delete()
                                }
                            } catch (_: Exception) {
                            }
                        }
                    }
                    result.success(true)
                }

                "startHostService" -> {
                    val title = call.argument<String>("title") ?: "LanBeam Wi-Fi Host"
                    val text = call.argument<String>("text") ?: ""
                    try {
                        LanBeamHostService.start(this, title, text)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                "stopHostService" -> {
                    try {
                        LanBeamHostService.stop(this)
                    } catch (_: Exception) {
                    }
                    result.success(true)
                }

                "getDeviceName" -> {
                    val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
                    val model = Build.MODEL?.trim().orEmpty()
                    val label = when {
                        model.isEmpty() -> "Android Phone"
                        manufacturer.isNotEmpty() && !model.startsWith(manufacturer, ignoreCase = true) ->
                            "${manufacturer.replaceFirstChar { it.uppercase() }} $model"
                        else -> model
                    }
                    result.success(label)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun cleanupStaleShareCache() {
        try {
            val shareDir = File(cacheDir, "shared_intake")
            if (!shareDir.isDirectory) return
            val cutoff = System.currentTimeMillis() - STALE_CACHE_MS
            shareDir.listFiles()?.forEach { file ->
                if (file.isFile && file.lastModified() < cutoff) {
                    file.delete()
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun saveFileToPublicStorage(source: File, fileName: String, mimeType: String): Map<String, String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val isImage = mimeType.startsWith("image/")
            val isVideo = mimeType.startsWith("video/")
            val collection = when {
                isImage -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                isVideo -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                else -> MediaStore.Downloads.EXTERNAL_CONTENT_URI
            }
            val relDir = when {
                isImage -> Environment.DIRECTORY_PICTURES + "/LanBeam"
                isVideo -> Environment.DIRECTORY_MOVIES + "/LanBeam"
                else -> Environment.DIRECTORY_DOWNLOADS + "/LanBeam"
            }

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relDir)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val resolver = contentResolver
            val insertedUri = resolver.insert(collection, values)
                ?: throw IllegalStateException("MediaStore insert returned null")

            try {
                resolver.openOutputStream(insertedUri)?.use { out ->
                    FileInputStream(source).use { input ->
                        input.copyTo(out, COPY_BUFFER_SIZE)
                    }
                } ?: throw IllegalStateException("Could not open MediaStore output stream")

                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(insertedUri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(insertedUri, null, null)
                throw e
            }

            return mapOf(
                "uri" to insertedUri.toString(),
                "displayPath" to "$relDir/$fileName",
            )
        } else {
            val hasLegacyWritePerm = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ) == PackageManager.PERMISSION_GRANTED
            @Suppress("DEPRECATION")
            val downloadsRoot = if (hasLegacyWritePerm) {
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            } else {
                getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
            }
            val targetDir = File(downloadsRoot, "LanBeam").apply { mkdirs() }
            var dest = File(targetDir, fileName)
            var idx = 1
            while (dest.exists()) {
                val dot = fileName.lastIndexOf('.')
                val nextName = if (dot > 0) {
                    "${fileName.substring(0, dot)} ($idx)${fileName.substring(dot)}"
                } else {
                    "$fileName ($idx)"
                }
                dest = File(targetDir, nextName)
                idx++
            }
            FileInputStream(source).use { input ->
                FileOutputStream(dest).use { out ->
                    input.copyTo(out, COPY_BUFFER_SIZE)
                }
            }
            MediaScannerConnection.scanFile(this, arrayOf(dest.absolutePath), arrayOf(mimeType), null)
            return mapOf(
                "uri" to dest.absolutePath,
                "displayPath" to dest.absolutePath,
            )
        }
    }

    private fun openDownloadedFile(uriOrPath: String, mimeType: String): Boolean {
        return try {
            val contentUri = if (uriOrPath.startsWith("content://")) {
                Uri.parse(uriOrPath)
            } else {
                FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.fileprovider",
                    File(uriOrPath),
                )
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, mimeType.ifBlank { "*/*" })
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, null))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openExternalUrl(url: String): Boolean {
        return try {
            val parsed = Uri.parse(url)
            if (parsed.scheme != "http" && parsed.scheme != "https") return false
            val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun handleShareIntentAsync(intent: Intent?, deliverLive: Boolean) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        // Extract URIs/text quickly on the main thread, then copy streams off the main thread
        val uris = mutableListOf<Uri>()
        var sharedText: String? = null

        if (action == Intent.ACTION_SEND) {
            val streamUri = getParcelableUri(intent, Intent.EXTRA_STREAM)
            if (streamUri != null) {
                uris.add(streamUri)
            } else {
                sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
            }
        } else {
            uris.addAll(getParcelableUriList(intent, Intent.EXTRA_STREAM))
        }

        if (uris.isEmpty() && sharedText.isNullOrEmpty()) return

        ioExecutor.execute {
            val files = mutableListOf<Map<String, String>>()
            for (uri in uris) {
                copyUriToCache(uri)?.let { files.add(it) }
            }
            if (files.isEmpty() && sharedText.isNullOrEmpty()) return@execute

            val payload = mutableMapOf<String, Any>()
            if (files.isNotEmpty()) payload["files"] = files
            if (!sharedText.isNullOrEmpty()) payload["text"] = sharedText

            mainHandler.post {
                if ((deliverLive || shareConsumerReady) && methodChannel != null) {
                    // Deliver immediately to active Flutter UI without stranding in pendingShare
                    pendingShare = null
                    methodChannel?.invokeMethod("onShareReceived", payload)
                } else {
                    pendingShare = payload
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUri(intent: Intent, key: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Uri::class.java)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUriList(intent: Intent, key: String): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(key, Uri::class.java) ?: emptyList()
        } else {
            intent.getParcelableArrayListExtra(key) ?: emptyList()
        }
    }

    private fun copyUriToCache(uri: Uri): Map<String, String>? {
        return try {
            val displayName = resolveDisplayName(uri) ?: "shared_${System.currentTimeMillis()}"
            val safeName = displayName.replace(Regex("[/\\\\:*?\"<>|]"), "_")
            val shareDir = File(cacheDir, "shared_intake").apply { mkdirs() }
            val outFile = File(shareDir, "${System.currentTimeMillis()}_$safeName")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output, COPY_BUFFER_SIZE)
                }
            } ?: return null
            mapOf("path" to outFile.absolutePath, "name" to safeName)
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) return cursor.getString(idx)
            }
        }
        return uri.lastPathSegment
    }
}

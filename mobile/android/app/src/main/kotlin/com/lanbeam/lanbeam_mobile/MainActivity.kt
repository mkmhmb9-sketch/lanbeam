package com.lanbeam.lanbeam_mobile

import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.lanbeam.lanbeam_mobile/native"
    }

    private var methodChannel: MethodChannel? = null
    private var pendingShare: Map<String, Any>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = handleShareIntent(intent)
        if (payload != null) {
            methodChannel?.invokeMethod("onShareReceived", payload)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumePendingShare" -> {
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
                    try {
                        val saved = saveFileToPublicStorage(File(sourcePath), fileName, mimeType)
                        result.success(saved)
                    } catch (e: Exception) {
                        result.error("SAVE_FAILED", e.message, null)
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

                else -> result.notImplemented()
            }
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

            resolver.openOutputStream(insertedUri)?.use { out ->
                FileInputStream(source).use { input ->
                    input.copyTo(out)
                }
            } ?: throw IllegalStateException("Could not open MediaStore output stream")

            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(insertedUri, values, null, null)

            return mapOf(
                "uri" to insertedUri.toString(),
                "displayPath" to "$relDir/$fileName",
            )
        } else {
            @Suppress("DEPRECATION")
            val downloadsRoot = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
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
                    input.copyTo(out)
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

    private fun handleShareIntent(intent: Intent?): Map<String, Any>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null

        val files = mutableListOf<Map<String, String>>()
        var sharedText: String? = null

        if (action == Intent.ACTION_SEND) {
            val streamUri = getParcelableUri(intent, Intent.EXTRA_STREAM)
            if (streamUri != null) {
                copyUriToCache(streamUri)?.let { files.add(it) }
            } else {
                sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
            }
        } else {
            val uris = getParcelableUriList(intent, Intent.EXTRA_STREAM)
            for (uri in uris) {
                copyUriToCache(uri)?.let { files.add(it) }
            }
        }

        if (files.isEmpty() && sharedText.isNullOrEmpty()) return null

        val payload = mutableMapOf<String, Any>()
        if (files.isNotEmpty()) payload["files"] = files
        if (!sharedText.isNullOrEmpty()) payload["text"] = sharedText
        pendingShare = payload
        return payload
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
                    input.copyTo(output)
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

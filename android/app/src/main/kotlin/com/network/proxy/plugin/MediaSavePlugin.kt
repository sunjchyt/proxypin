package com.network.proxy.plugin

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * 原生媒体保存通道：Android 10+ 走 MediaStore 写入 Pictures/<subDir> 与 Movies/<subDir>，无需存储权限。
 */
class MediaSavePlugin(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "com.network.proxy/media_save"

        fun register(flutterEngine: FlutterEngine, context: Context) {
            val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            channel.setMethodCallHandler(MediaSavePlugin(context.applicationContext))
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "saveImage" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val fileName = call.argument<String>("fileName") ?: "mt_${System.currentTimeMillis()}.jpg"
                val mimeType = call.argument<String>("mimeType") ?: "image/jpeg"
                val subDir = call.argument<String>("subDir") ?: "门店素材"

                if (bytes == null || bytes.isEmpty()) {
                    result.error("EMPTY_BYTES", "Image bytes are empty", null)
                    return
                }

                try {
                    val savedPath = saveImageToGallery(bytes, fileName, mimeType, subDir)
                    result.success(savedPath)
                } catch (e: Exception) {
                    result.error("SAVE_FAILED", e.message ?: "Save failed", null)
                }
            }
            "saveVideo" -> {
                val filePath = call.argument<String>("filePath")
                val fileName = call.argument<String>("fileName") ?: "mt_video_${System.currentTimeMillis()}.mp4"
                val mimeType = call.argument<String>("mimeType") ?: "video/mp4"
                val subDir = call.argument<String>("subDir") ?: "门店素材"

                if (filePath.isNullOrEmpty() || !File(filePath).exists()) {
                    result.error("FILE_NOT_FOUND", "Video source file not found", null)
                    return
                }

                try {
                    val savedPath = saveVideoToGallery(File(filePath), fileName, mimeType, subDir)
                    result.success(savedPath)
                } catch (e: Exception) {
                    result.error("SAVE_FAILED", e.message ?: "Save video failed", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun saveImageToGallery(bytes: ByteArray, fileName: String, mimeType: String, subDir: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relativePath = "${Environment.DIRECTORY_PICTURES}/$subDir"
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                put(MediaStore.Images.Media.RELATIVE_PATH, relativePath)
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }

            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert returned null")

            try {
                resolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes)
                    out.flush()
                } ?: throw IllegalStateException("Unable to open output stream for $uri")

                val done = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                return "$relativePath/$fileName"
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            val baseDir = context.getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: context.filesDir
            val targetDir = File(baseDir, subDir)
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val outFile = File(targetDir, fileName)
            FileOutputStream(outFile).use { fos ->
                fos.write(bytes)
                fos.flush()
            }
            MediaScannerConnection.scanFile(context, arrayOf(outFile.absolutePath), arrayOf(mimeType), null)
            return outFile.absolutePath
        }
    }

    private fun saveVideoToGallery(sourceFile: File, fileName: String, mimeType: String, subDir: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relativePath = "${Environment.DIRECTORY_MOVIES}/$subDir"
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Video.Media.MIME_TYPE, mimeType)
                put(MediaStore.Video.Media.RELATIVE_PATH, relativePath)
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }

            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore video insert returned null")

            try {
                resolver.openOutputStream(uri)?.use { out ->
                    sourceFile.inputStream().use { input ->
                        input.copyTo(out)
                    }
                    out.flush()
                } ?: throw IllegalStateException("Unable to open video output stream for $uri")

                val done = ContentValues().apply {
                    put(MediaStore.Video.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                return "$relativePath/$fileName"
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            val baseDir = context.getExternalFilesDir(Environment.DIRECTORY_MOVIES) ?: context.filesDir
            val targetDir = File(baseDir, subDir)
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val outFile = File(targetDir, fileName)
            sourceFile.copyTo(outFile, overwrite = true)
            MediaScannerConnection.scanFile(context, arrayOf(outFile.absolutePath), arrayOf(mimeType), null)
            return outFile.absolutePath
        }
    }
}

package com.omegaplayer.omega_player

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/// USB bellek ve MediaStore'un görmediği klasörler (Android klasör seçicisi, SAF).
/// Flutter tarafı lib/local_media_io.dart, kanal "omega/saf":
///   pick → {uri, name} | null   (izin kalıcı alınır)
///   list {uri} → [{uri, name, size, modified}] | null (klasöre ulaşılamıyor: bellek takılı değil)
///   probe {uris} → [{uri, durationMs, width, height}]
///   thumb {uri} → JPEG bayt | null
///   release {uri}
class FolderAccess(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val REQ = 4711
        private val EXTS = setOf("mp4", "mkv", "avi", "mov", "m4v", "webm", "ts", "m2ts", "wmv", "flv", "3gp", "mpg", "mpeg")
    }

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "omega/saf").setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(result)
                // Android TV'lerin çoğunda (Mi Stick) klasör seçici yok.
                "canPick" -> result.success(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).resolveActivity(activity.packageManager) != null)
                "list" -> bg(result) { list(Uri.parse(call.argument<String>("uri")!!)) }
                "probe" -> bg(result) { (call.argument<List<String>>("uris") ?: emptyList()).map { probe(it) } }
                "thumb" -> bg(result) { thumb(Uri.parse(call.argument<String>("uri")!!)) }
                "release" -> {
                    try {
                        activity.contentResolver.releasePersistableUriPermission(
                            Uri.parse(call.argument<String>("uri")!!), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: Exception) {
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun bg(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            val v = try { work() } catch (_: Exception) { null }
            main.post { result.success(v) }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        pending?.success(null)
        pending = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        try {
            activity.startActivityForResult(i, REQ)
        } catch (_: Exception) {
            pending = null
            result.success(null)
        }
    }

    /// MainActivity.onActivityResult buraya iletir.
    fun onResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ) return false
        val r = pending ?: return true
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            r.success(null)
            return true
        }
        try {
            activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: Exception) {
        }
        r.success(mapOf("uri" to uri.toString(), "name" to folderName(uri)))
        return true
    }

    private fun folderName(tree: Uri): String {
        try {
            val doc = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
            activity.contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0)?.let { n -> if (n.isNotBlank()) return n }
            }
        } catch (_: Exception) {
        }
        return DocumentsContract.getTreeDocumentId(tree).substringAfterLast(':').substringAfterLast('/').ifBlank { "USB bellek" }
    }

    /// Alt klasörler dahil video dosyaları (gizli klasörler atlanır, en çok 3000 dosya).
    private fun list(tree: Uri): List<Map<String, Any?>>? {
        val out = mutableListOf<Map<String, Any?>>()
        val stack = ArrayDeque<String>()
        stack.add(DocumentsContract.getTreeDocumentId(tree))
        val cols = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        var first = true
        while (stack.isNotEmpty() && out.size < 3000) {
            val id = stack.removeLast()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            val c = try {
                activity.contentResolver.query(children, cols, null, null, null)
            } catch (_: Exception) {
                null
            }
            if (c == null) {
                if (first) return null // kök klasöre ulaşılamıyor: bellek takılı değil ya da izin gitti
                continue
            }
            first = false
            c.use {
                while (it.moveToNext()) {
                    val docId = it.getString(0) ?: continue
                    val name = it.getString(1) ?: ""
                    val mime = it.getString(2) ?: ""
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (!name.startsWith(".")) stack.add(docId)
                        continue
                    }
                    if (mime.startsWith("video/") || name.substringAfterLast('.', "").lowercase() in EXTS) {
                        out.add(mapOf(
                            "uri" to DocumentsContract.buildDocumentUriUsingTree(tree, docId).toString(),
                            "name" to name,
                            "size" to it.getLong(3),
                            "modified" to it.getLong(4),
                        ))
                    }
                }
            }
        }
        return out
    }

    private fun probe(uri: String): Map<String, Any?> {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(activity, Uri.parse(uri))
            var w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            var h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (rot == 90 || rot == 270) w = h.also { h = w }
            mapOf(
                "uri" to uri,
                "durationMs" to (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L),
                "width" to w,
                "height" to h,
            )
        } catch (_: Exception) {
            mapOf("uri" to uri, "durationMs" to 0L, "width" to 0, "height" to 0)
        } finally {
            try { r.release() } catch (_: Exception) {}
        }
    }

    /// Süresinin %22'sinden kare (sunucudaki kare kapakla aynı oran), 512 px genişlik.
    private fun thumb(uri: Uri): ByteArray? {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(activity, uri)
            val dur = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val at = (dur * 220L).coerceAtLeast(1_000_000L) // µs: süre(ms) × 0.22 × 1000
            val bmp: Bitmap = (if (Build.VERSION.SDK_INT >= 27) r.getScaledFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 512, 288)
            else r.getFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)) ?: return null
            val s = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 82, s)
            return s.toByteArray()
        } catch (_: Exception) {
            return null
        } finally {
            try { r.release() } catch (_: Exception) {}
        }
    }
}

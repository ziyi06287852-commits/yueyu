package com.ziyi06287852.yueyu

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.io.FileOutputStream
import java.util.Locale

/// 用 Storage Access Framework 递归列出 / 复制用户选中目录里的 TXT 与 EPUB。
/// 不依赖广泛存储权限，也不把整文件一次性读进 Java 堆再交给 Dart。
object FolderTreeScanner {
    private val bookExtensions = setOf("txt", "epub")

    fun listBookFiles(context: Context, treeUri: Uri): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        val rootId = DocumentsContract.getTreeDocumentId(treeUri)
        walk(context, treeUri, rootId, "", results)
        results.sortBy { (it["relativePath"] as? String).orEmpty() }
        return results
    }

    fun copyDocumentToCache(context: Context, documentUri: Uri, displayName: String): String {
        val dir = File(context.cacheDir, "folder_import")
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("无法创建临时目录。")
        }
        val safeName = sanitizeFileName(displayName)
        // 用独立子目录保证并发复制不互相覆盖，同时保留原始文件名，
        // 避免导入后书名变成「时间戳_原名」。
        val destDir = File(dir, System.nanoTime().toString())
        if (!destDir.exists() && !destDir.mkdirs()) {
            throw IllegalStateException("无法创建临时目录。")
        }
        val dest = File(destDir, safeName)
        context.contentResolver.openInputStream(documentUri).use { input ->
            if (input == null) {
                throw IllegalStateException("无法读取这个文件。")
            }
            FileOutputStream(dest).use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    output.write(buffer, 0, read)
                }
                output.flush()
            }
        }
        return dest.absolutePath
    }

    fun deleteCachedCopy(context: Context, path: String) {
        val cacheRoot = File(context.cacheDir, "folder_import").canonicalFile
        val target = File(path).canonicalFile
        if (!target.path.startsWith(cacheRoot.path + File.separator) && target != cacheRoot) {
            return
        }
        if (target.isFile) {
            target.delete()
            val parent = target.parentFile
            if (parent != null &&
                parent != cacheRoot &&
                parent.path.startsWith(cacheRoot.path + File.separator) &&
                parent.list()?.isEmpty() == true
            ) {
                parent.delete()
            }
        }
    }

    private fun walk(
        context: Context,
        treeUri: Uri,
        documentId: String,
        relativeDir: String,
        out: MutableList<Map<String, Any?>>,
    ) {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, documentId)
        val projection =
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
            )
        context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            if (idIndex < 0 || nameIndex < 0) return
            while (cursor.moveToNext()) {
                val childId = cursor.getString(idIndex) ?: continue
                val name = cursor.getString(nameIndex) ?: continue
                val mime = if (mimeIndex >= 0) cursor.getString(mimeIndex) else null
                val childRelative =
                    if (relativeDir.isEmpty()) name else "$relativeDir/$name"
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    walk(context, treeUri, childId, childRelative, out)
                    continue
                }
                if (!isSupportedBookFileName(name)) continue
                val size =
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                        cursor.getLong(sizeIndex)
                    } else {
                        -1L
                    }
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                out.add(
                    mapOf(
                        "name" to name,
                        "relativePath" to childRelative,
                        "size" to size,
                        "uri" to docUri.toString(),
                    ),
                )
            }
        }
    }

    fun isSupportedBookFileName(fileName: String): Boolean {
        val dot = fileName.lastIndexOf('.')
        if (dot < 0 || dot == fileName.length - 1) return false
        val ext = fileName.substring(dot + 1).lowercase(Locale.ROOT)
        return bookExtensions.contains(ext)
    }

    private fun sanitizeFileName(displayName: String): String {
        val base = displayName.replace('\\', '_').replace('/', '_')
        val cleaned = base.ifBlank { "book.bin" }
        return if (cleaned.length > 80) cleaned.substring(cleaned.length - 80) else cleaned
    }
}

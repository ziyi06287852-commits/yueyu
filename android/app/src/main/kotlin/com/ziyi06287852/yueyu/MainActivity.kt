package com.ziyi06287852.yueyu

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickDirectory" -> pickDirectory(result)
                    "listBookFiles" -> {
                        val treeUri = call.argument<String>("treeUri")
                        if (treeUri.isNullOrEmpty()) {
                            result.error("bad_args", "缺少文件夹授权。", null)
                        } else {
                            runOffMain(result, "list_failed", "无法读取所选文件夹。") {
                                FolderTreeScanner.listBookFiles(this, Uri.parse(treeUri))
                            }
                        }
                    }
                    "copyDocumentToCache" -> {
                        val uri = call.argument<String>("uri")
                        val name = call.argument<String>("name") ?: "book.bin"
                        if (uri.isNullOrEmpty()) {
                            result.error("bad_args", "缺少文件授权。", null)
                        } else {
                            runOffMain(result, "copy_failed", "无法读取这个文件。") {
                                FolderTreeScanner.copyDocumentToCache(
                                    this,
                                    Uri.parse(uri),
                                    name,
                                )
                            }
                        }
                    }
                    "deleteCachedCopy" -> {
                        val path = call.argument<String>("path")
                        if (!path.isNullOrEmpty()) {
                            FolderTreeScanner.deleteCachedCopy(this, path)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun pickDirectory(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "已有文件夹选择在进行。", null)
            return
        }
        pendingPickResult = result
        val intent =
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            }
        startActivityForResult(intent, REQUEST_OPEN_TREE)
    }

    @Deprecated("FlutterActivity still dispatches results through this callback.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_OPEN_TREE) return
        val pending = pendingPickResult ?: return
        pendingPickResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pending.success(null)
            return
        }
        val uri = data.data!!
        try {
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: SecurityException) {
            // 本次扫描用临时授权即可，拿不到持久授权也不阻断导入。
        }
        pending.success(uri.toString())
    }

    override fun onDestroy() {
        pendingPickResult?.success(null)
        pendingPickResult = null
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun runOffMain(
        result: MethodChannel.Result,
        errorCode: String,
        fallback: String,
        block: () -> Any?,
    ) {
        executor.execute {
            try {
                val value = block()
                runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error(errorCode, error.message ?: fallback, null)
                }
            }
        }
    }

    companion object {
        const val CHANNEL = "com.ziyi06287852.yueyu/folder_scan"
        const val REQUEST_OPEN_TREE = 0x5959
    }
}

package dev.morg.morg

import android.database.ContentObserver
import android.database.Cursor
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private val io = Executors.newCachedThreadPool()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.morg/documents")
            .setMethodCallHandler { call, result ->
                val uri = Uri.parse(call.argument<String>("uri"))
                val action: () -> Any? =
                    when (call.method) {
                        "awaitChildren" -> { -> awaitChildren(uri) }
                        "read" -> { -> read(uri) }
                        "name" -> { -> displayName(uri) }
                        "delete" -> { -> DocumentsContract.deleteDocument(contentResolver, uri) }
                        "createDirectory" -> { -> createDirectory(uri, call.argument<String>("name")!!) }
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                io.execute {
                    try {
                        val value = action()
                        runOnUiThread { result.success(value) }
                    } catch (error: Exception) {
                        runOnUiThread { result.error("DocumentsError", error.message, null) }
                    }
                }
            }
    }

    override fun onDestroy() {
        io.shutdown()
        super.onDestroy()
    }

    // Provider calls are IPC (and may hit the network), so none of them runs on the UI thread,
    // where saf_util sends some of its own.
    // A bare tree URI (tree/X) stands for its root document; any other URI already names a document.
    // Decided from the URI alone: isDocumentUri also asks the package manager about the provider.
    private fun document(uri: Uri): Uri =
        if (uri.pathSegments.size == 2 && uri.pathSegments[0] == "tree") {
            DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
        } else {
            uri
        }

    private fun displayName(uri: Uri): String? =
        contentResolver
            .query(document(uri), arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }

    private fun createDirectory(parent: Uri, name: String): String =
        DocumentsContract
            .createDocument(contentResolver, document(parent), DocumentsContract.Document.MIME_TYPE_DIR, name)
            ?.toString() ?: throw FileNotFoundException("Could not create $name in $parent")

    // Cloud providers such as Google Drive may download the file before the first byte arrives,
    // so this never runs on the Flutter UI thread (saf_stream's readFileBytes does, through JNI).
    private fun read(document: Uri): ByteArray =
        contentResolver.openInputStream(document)?.use { it.readBytes() }
            ?: throw FileNotFoundException(document.toString())

    // Cloud providers such as Google Drive answer from a cache and set EXTRA_LOADING while
    // they fetch the real listing, then notify the cursor's URI. DocumentsUI waits for that.
    private fun awaitChildren(directory: Uri): Boolean {
        val id = DocumentsContract.getDocumentId(document(directory))
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(directory, id)
        val projection = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
        fun Cursor.loading() = extras?.getBoolean(DocumentsContract.EXTRA_LOADING) == true
        contentResolver.query(children, projection, null, null, null)?.use { cursor ->
            if (!cursor.loading()) return false
            val loaded = CountDownLatch(1)
            val observer =
                object : ContentObserver(null) {
                    override fun onChange(selfChange: Boolean) = loaded.countDown()
                }
            contentResolver.registerContentObserver(cursor.notificationUri ?: children, true, observer)
            try {
                // The fetch may have finished before the observer was registered.
                val stillLoading =
                    contentResolver.query(children, projection, null, null, null)?.use { it.loading() } ?: false
                return !stillLoading || loaded.await(LOADING_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            } finally {
                contentResolver.unregisterContentObserver(observer)
            }
        }
        return false
    }

    private companion object {
        const val LOADING_TIMEOUT_SECONDS = 10L
    }
}

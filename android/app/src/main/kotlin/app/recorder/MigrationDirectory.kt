package app.recorder

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.io.InputStream
import java.security.MessageDigest

/** Copy a verified private migration archive to a user-selected SAF tree.
 * Read every destination back before reporting success. Only the newly
 * created child is eligible for cleanup if the provider fails partway.
 */
internal object MigrationDirectory {
    fun export(resolver: ContentResolver, tree: Uri, source: File) {
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val target = DocumentsContract.createDocument(resolver, parent,
            DocumentsContract.Document.MIME_TYPE_DIR, "Meconomics-升级前备份-${System.currentTimeMillis()}")
            ?: error("无法创建备份文件夹")
        try {
            copyChildren(resolver, source, target)
        } catch (error: Exception) {
            try { DocumentsContract.deleteDocument(resolver, target) } catch (_: Exception) { }
            throw error
        }
    }

    private fun copyChildren(resolver: ContentResolver, source: File, parent: Uri) {
        val children = source.listFiles() ?: error("无法读取归档")
        for (file in children) {
            require(file.canonicalFile.parentFile == source.canonicalFile)
            val type = if (file.isDirectory) DocumentsContract.Document.MIME_TYPE_DIR
                else if (file.extension == "json") "application/json" else "application/octet-stream"
            val dest = DocumentsContract.createDocument(resolver, parent, type, file.name)
                ?: error("无法创建目标文件")
            // Some document providers silently alter a requested file name.
            // The manifest refers to exact names and cannot be restored otherwise.
            resolver.query(dest, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null, null, null).use { cursor ->
                require(cursor != null && cursor.moveToFirst() && cursor.getString(0) == file.name)
            }
            if (file.isDirectory) {
                copyChildren(resolver, file, dest)
            } else {
                val digest = MessageDigest.getInstance("SHA-256")
                val buffer = ByteArray(64 * 1024)
                resolver.openOutputStream(dest, "wt").use { output ->
                    requireNotNull(output)
                    file.inputStream().use { input ->
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                            digest.update(buffer, 0, count)
                        }
                    }
                    output.flush()
                }
                val saved = resolver.openInputStream(dest).use { input ->
                    hash(requireNotNull(input), buffer)
                }
                require(MessageDigest.isEqual(digest.digest(), saved)) { "目标文件校验失败" }
            }
        }
    }

    private fun hash(input: InputStream, buffer: ByteArray): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            digest.update(buffer, 0, count)
        }
        return digest.digest()
    }
}

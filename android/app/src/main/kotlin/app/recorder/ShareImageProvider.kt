package app.recorder

import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.core.content.FileProvider
import java.io.FileNotFoundException

/** Even an accidentally broader URI grant cannot turn sharing into a write. */
class ShareImageProvider : FileProvider() {
    override fun getType(uri: Uri): String? {
        // Android's system MIME map does not consistently know .md. Keep the
        // provider's metadata consistent with the ACTION_SEND document type.
        if (uri.pathSegments.firstOrNull() == "documents") {
            val name = uri.lastPathSegment ?: return super.getType(uri)
            val mime = when (name.substringAfterLast('.')) {
                "pdf" -> "application/pdf"
                "md" -> "text/markdown"
                "zip" -> "application/zip"
                else -> return super.getType(uri)
            }
            if (DocumentShareFiles.validName(name, mime)) return mime
        }
        return super.getType(uri)
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        require(mode == "r") { "分享文件仅允许读取。" }
        return super.openFile(uri, mode) ?: throw FileNotFoundException("分享文件不可读取。")
    }
}

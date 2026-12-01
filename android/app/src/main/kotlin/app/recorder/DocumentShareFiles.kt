package app.recorder

import java.io.File
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.UUID

/** Generated reading documents only, isolated from photo and backup caches. */
internal object DocumentShareFiles {
    const val MAX_BYTES = 64 * 1024 * 1024
    private const val CACHE_BUDGET = 128L * 1024 * 1024
    private const val RETAIN_MS = 7L * 24 * 60 * 60 * 1000
    private val namePattern = Regex("(?:Meconomics|Recorder)-(life|ledger|combined)-[0-9]{8}-[0-9]{8}\\.(pdf|md|zip)")

    fun validName(name: String, mime: String): Boolean {
        if (!name.matches(namePattern)) return false
        val expected = when (name.substringAfterLast('.')) {
            "pdf" -> "application/pdf"
            "md" -> "text/markdown"
            "zip" -> "application/zip"
            else -> return false
        }
        return mime == expected
    }

    fun validate(bytes: ByteArray, name: String, mime: String) {
        require(validName(name, mime) && bytes.size in 1..MAX_BYTES)
        when (mime) {
            "application/pdf" -> {
                require(bytes.size >= 12 && String(bytes, 0, 5, Charsets.US_ASCII) == "%PDF-")
                val tailStart = maxOf(0, bytes.size - 64)
                require(String(bytes, tailStart, bytes.size - tailStart, Charsets.US_ASCII).trimEnd().endsWith("%%EOF"))
            }
            "application/zip" -> {
                require(bytes.size >= 22 && bytes[0] == 80.toByte() && bytes[1] == 75.toByte() &&
                    bytes[2] == 3.toByte() && bytes[3] == 4.toByte())
                // Our encoder emits archives without a comment. Reject a
                // truncated archive before granting another app a URI.
                val end = bytes.size - 22
                require(bytes[end] == 80.toByte() && bytes[end + 1] == 75.toByte() &&
                    bytes[end + 2] == 5.toByte() && bytes[end + 3] == 6.toByte() &&
                    bytes[bytes.size - 2] == 0.toByte() && bytes[bytes.size - 1] == 0.toByte())
            }
            "text/markdown" -> {
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes))
            }
        }
    }

    fun write(cacheDir: File, bytes: ByteArray, name: String, mime: String, sharing: Boolean = true): File {
        validate(bytes, name, mime)
        val directory = File(cacheDir, if (sharing) "recorder-documents" else "recorder-document-save")
        check(directory.isDirectory || directory.mkdirs())
        val now = System.currentTimeMillis()
        // Recipients may read after the chooser closes; only expired generated
        // directories are reclaimed, and Android may evict its cache sooner.
        directory.listFiles()?.filter { it.isDirectory && now - it.lastModified() > RETAIN_MS }
            ?.forEach { it.deleteRecursively() }
        val retained = directory.walkTopDown().filter { it.isFile }.sumOf { it.length() }
        check(retained + bytes.size <= CACHE_BUDGET) { "分享临时文件较多，请改用保存文件，或稍后重试。" }
        val folder = File(directory, UUID.randomUUID().toString())
        check(folder.mkdirs())
        val target = File(folder, name)
        try {
            target.outputStream().use { it.write(bytes); it.flush() }
            return target
        } catch (error: Exception) {
            folder.deleteRecursively()
            throw error
        }
    }

    /** Returns only after every byte, flush and close succeeds. A null SAF
     * stream is a failure too. Never remove the prepared source or originals. */
    fun save(source: File, openOutput: () -> OutputStream?, removePartial: () -> Unit) {
        try {
            requireNotNull(openOutput()) { "无法写入所选位置。" }.use { output ->
                source.inputStream().use { input -> input.copyTo(output, 64 * 1024) }
                output.flush()
            }
        } catch (error: Exception) {
            // Some document providers cannot remove a failed destination. The
            // caller still reports failure and never promises cleanup succeeded.
            try { removePartial() } catch (_: Exception) {}
            throw error
        }
    }
}

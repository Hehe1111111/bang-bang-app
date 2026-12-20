package app.bangbang.engine

import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import okhttp3.OkHttpClient
import okhttp3.Request

/** Keeps a partial response only when its identity can be checked on resume. */
internal class PackageDownload(private val client: OkHttpClient) {
    private val limit = 200L * 1024 * 1024
    private val range = Regex("bytes ([0-9]+)-([0-9]+)/([0-9]+)")

    private val locks = ConcurrentHashMap<String, Any>()

    /** One writer per file: a look-ahead and a restore may want the same one. */
    fun fetch(url: String, destination: File, size: Long?, blobSha: String?) =
        synchronized(locks.getOrPut(destination.absolutePath) { Any() }) {
            download(url, destination, size, blobSha)
        }

    private fun download(url: String, destination: File, size: Long?, blobSha: String?) {
        require(size == null || size in 1..limit) { "Invalid package size" }
        if (valid(destination, size, blobSha)) return

        destination.parentFile?.mkdirs()
        // Per link, so trying another source does not throw away this one's part.
        val stem = "${destination.name}.${Integer.toHexString(url.hashCode())}"
        val partial = File(destination.parentFile, "$stem.part")
        val metadata = File(destination.parentFile, "$stem.resume")
        fun reset() {
            partial.delete()
            metadata.delete()
        }
        val identity = "$url\n${size ?: ""}\n${blobSha ?: ""}\n"
        repeat(2) {
            val previous = if (metadata.isFile) metadata.readText() else ""
            var offset = partial.length()
            val validator = previous.takeIf { it.startsWith(identity) }?.removePrefix(identity)
            if (validator == null || (validator.isEmpty() && blobSha == null) ||
                offset > limit || (size != null && offset >= size)
            ) {
                reset()
                offset = 0
            }
            val request = Request.Builder().url(url).header("Accept-Encoding", "identity")
            if (offset > 0) {
                request.header("Range", "bytes=$offset-")
                if (!validator.isNullOrEmpty()) request.header("If-Range", validator)
            }

            client.newCall(request.build()).execute().use { response ->
                if (response.code == 416 && offset > 0) {
                    reset()
                    return@use
                }
                check(response.code == 200 || response.code == 206) { "HTTP ${response.code}" }
                val body = checkNotNull(response.body) { "Download response is empty" }
                val etag = response.header("ETag")?.takeIf { it.startsWith('"') && it.endsWith('"') }
                val total: Long
                if (response.code == 206) {
                    val header = response.header("Content-Range").orEmpty()
                    val match = range.matchEntire(header)
                    val start = match?.groupValues?.get(1)?.toLongOrNull()
                    val end = match?.groupValues?.get(2)?.toLongOrNull()
                    val length = match?.groupValues?.get(3)?.toLongOrNull()
                    if (offset == 0L || start != offset || length == null || offset >= length ||
                        end != length - 1 || (!validator.isNullOrEmpty() && etag != validator)
                    ) {
                        reset()
                        return@use
                    }
                    total = length
                } else {
                    offset = 0
                    reset()
                    total = body.contentLength()
                }
                if (total > limit || size != null && total >= 0 && total != size) {
                    reset()
                    error("Package size does not match the catalog")
                }
                val resumeTag = etag ?: validator.orEmpty().takeIf { offset > 0 }.orEmpty()
                if (resumeTag.isNotEmpty() || blobSha != null) {
                    metadata.writeText(identity + resumeTag)
                }

                val ceiling = size ?: total.takeIf { it >= 0 } ?: limit
                var written = offset
                FileOutputStream(partial, offset > 0).use { file ->
                    body.byteStream().use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count == -1) break
                            written += count
                            if (written > ceiling) {
                                reset()
                                error("Package exceeds its expected size")
                            }
                            file.write(buffer, 0, count)
                        }
                    }
                }
                check(total < 0 || written == total) { "Download interrupted at $written bytes" }
                if (!valid(partial, size, blobSha)) {
                    reset()
                    error("Downloaded package failed ZIP, size or checksum validation")
                }
                check(partial.renameTo(destination)) { "Could not store the download" }
                destination.parentFile?.listFiles()?.forEach {
                    if (it.name.startsWith("${destination.name}.") &&
                        (it.name.endsWith(".part") || it.name.endsWith(".resume"))
                    ) it.delete()
                }
                return
            }
        }
        error("The server returned an invalid download range")
    }

    private fun valid(file: File, size: Long?, blobSha: String?): Boolean {
        if (!file.isFile || file.length() !in 4..limit || size != null && file.length() != size) {
            return false
        }
        if (!file.inputStream().use { it.read() == 0x50 && it.read() == 0x4b }) return false
        if (blobSha == null) return true
        val digest = MessageDigest.getInstance("SHA-1")
        digest.update("blob ${file.length()}\u0000".toByteArray())
        file.inputStream().use { stream ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(buffer)
                if (count == -1) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
            .equals(blobSha, ignoreCase = true)
    }
}

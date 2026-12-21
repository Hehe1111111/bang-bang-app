package app.bangbang.engine

import java.io.File
import java.util.zip.ZipFile

internal const val PATCH_ENTRY = "bb_patch.json"
private const val MAX_ENTRIES = 10_000
private const val MAX_UNCOMPRESSED_BYTES = 512L * 1024 * 1024
private val UNITY_MAGIC = "UnityFS".toByteArray(Charsets.US_ASCII)

/** Extracts only usable entries and returns the paths written by this archive. */
internal fun extractSkinEntries(
    archive: ZipFile,
    target: File,
    selected: Set<String>? = null,
): List<String> {
    target.mkdirs()
    val canonicalTarget = target.canonicalPath
    val targetPrefix = canonicalTarget + File.separator
    val extracted = linkedSetOf<String>()
    val buffer = ByteArray(64 * 1024)
    val head = ByteArray(UNITY_MAGIC.size)
    var totalUncompressed = 0L
    val entries = archive.entries()
    var count = 0
    while (entries.hasMoreElements()) {
        val entry = entries.nextElement()
        if (++count > MAX_ENTRIES) throw SecurityException("Too many zip entries")
        val name = entry.name
        if (name == PATCH_ENTRY || selected != null && name !in selected) continue
        if (name.contains("..") || name.startsWith("/") || name.startsWith("\\") ||
            File(name).isAbsolute
        ) {
            throw SecurityException("Illegal zip entry: $name")
        }
        val output = File(target, name).canonicalFile
        if (!output.path.startsWith(targetPrefix) && output.path != canonicalTarget) {
            throw SecurityException("Zip entry '$name' attempts path traversal")
        }
        val relativePath = output.path.removePrefix(targetPrefix)
        if (relativePath == PATCH_ENTRY) continue
        if (entry.isDirectory) {
            output.mkdirs()
            continue
        }
        if (entry.size == 0L) continue

        archive.getInputStream(entry).use { input ->
            var written = 0L
            val unity = name.endsWith(".unity3d", ignoreCase = true)
            if (unity) {
                var headLen = 0
                while (headLen < head.size) {
                    val read = input.read(head, headLen, head.size - headLen)
                    if (read < 0) break
                    headLen += read
                }
                if (headLen < head.size || !head.contentEquals(UNITY_MAGIC)) return@use
            }
            output.parentFile?.mkdirs()
            output.outputStream().use { out ->
                if (unity) {
                    out.write(head)
                    written += head.size
                    totalUncompressed += head.size
                }
                var read = input.read(buffer)
                while (read > 0) {
                    totalUncompressed += read
                    if (totalUncompressed > MAX_UNCOMPRESSED_BYTES) {
                        throw SecurityException("Zip exceeds maximum uncompressed size")
                    }
                    out.write(buffer, 0, read)
                    written += read
                    read = input.read(buffer)
                }
            }
            if (totalUncompressed > MAX_UNCOMPRESSED_BYTES) {
                throw SecurityException("Zip exceeds maximum uncompressed size")
            }
            if (written > 0L && entry.size >= 0L && written != entry.size) {
                throw IllegalStateException(
                    "Incomplete entry '$name': expected ${entry.size} bytes, wrote $written"
                )
            }
            extracted.add(relativePath.replace(File.separatorChar, '/'))
        }
    }
    return extracted.toList()
}

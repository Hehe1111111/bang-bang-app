package app.bangbang.engine

import java.io.File
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.util.zip.CRC32

internal fun gameFingerprint(path: File): String {
    GameScope.requireGame(path.absolutePath)
    val file = path.canonicalFile
    GameScope.requireGame(file.path)
    val attrs = try {
        Os.stat(file.path)
    } catch (e: ErrnoException) {
        if (e.errno == OsConstants.ENOENT || e.errno == OsConstants.ENOTDIR) return ""
        throw e
    }
    if (!OsConstants.S_ISREG(attrs.st_mode)) return ""
    val crc = CRC32()
    file.inputStream().buffered().use { stream ->
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = stream.read(buffer)
            if (count < 0) break
            crc.update(buffer, 0, count)
        }
    }
    return "${attrs.st_size}:${crc.value}"
}

internal fun scopedCopy(source: File, target: File): Boolean {
    val src = source.canonicalFile
    val dst = target.canonicalFile
    GameScope.requireGameOrBackup(src.path)
    GameScope.requireGameOrBackup(dst.path)
    if (!src.isFile) return false
    val parent = checkNotNull(dst.parentFile)
    parent.mkdirs()
    val temporary = File.createTempFile(".bb-copy-", ".tmp", parent)
    try {
        src.copyTo(temporary, overwrite = true, bufferSize = 64 * 1024)
        check(temporary.renameTo(dst)) { "Could not replace $dst" }
    } finally {
        temporary.delete()
    }
    return true
}

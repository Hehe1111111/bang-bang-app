package app.bangbang.shizuku

import android.os.Process
import app.bangbang.engine.GameScope
import app.bangbang.engine.PATCH_ENTRY
import app.bangbang.engine.gameFingerprint
import app.bangbang.engine.scopedCopy
import app.bangbang.engine.SupportedGames
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipFile

/**
 * Runs inside the Shizuku (or root) server process with elevated privileges,
 * allowing the app to unzip into and delete from directories owned by other
 * apps (the MLBB data folder) that the normal app process cannot reach.
 *
 * This is NOT an Android Service. Shizuku starts a bare process with
 * app_process, creates this class through its no-arg constructor and casts the
 * result to IBinder, so it has to be the binder itself.
 */
private val UNITY_MAGIC = "UnityFS".toByteArray(Charsets.US_ASCII)

class UserService : IUnzipService.Stub() {

    override fun unzip(source: String, target: String, callback: IUnzipCallback?) {
        val srcFile = File(source)
        val targetDir = File(target)

        if (runCatching { GameScope.requireGame(target) }.isFailure) {
            callback?.onError("Target is outside the game folder")
            return
        }
        if (!srcFile.exists() || srcFile.length() <= 0L) {
            callback?.onError("Source file not found or empty")
            return
        }
        if (!targetDir.exists()) targetDir.mkdirs()
        if (!targetDir.isDirectory) {
            callback?.onError("Target is not a directory")
            return
        }

        val canonicalTarget = runCatching { targetDir.canonicalPath }.getOrNull() ?: targetDir.absolutePath
        val maxEntries = 10_000
        val maxTotalUncompressed = 512L * 1024 * 1024

        try {
            // ZipFile reads the central directory first, so a truncated or
            // incomplete archive fails here instead of extracting a partial set.
            ZipFile(srcFile).use { zf ->
                val archiveEntries = zf.entries()
                val totalEntries = zf.size().coerceAtLeast(1)
                var index = 0
                var totalUncompressed = 0L
                while (archiveEntries.hasMoreElements()) {
                    val entry = archiveEntries.nextElement()
                    index++
                    if (index > maxEntries) {
                        throw SecurityException("Too many zip entries")
                    }
                    val entryName = entry.name
                    if (entryName == PATCH_ENTRY) continue
                    // Prevent zip slip / path traversal
                    if (entryName.contains("..") || entryName.startsWith("/") || entryName.startsWith("\\") || File(entryName).isAbsolute) {
                        throw SecurityException("Illegal zip entry: $entryName")
                    }
                    val outFile = File(targetDir, entryName).canonicalFile
                    if (!outFile.path.startsWith(canonicalTarget + File.separator) && outFile.path != canonicalTarget) {
                        throw SecurityException("Zip entry '$entryName' attempts path traversal")
                    }
                    if (outFile.path == "$canonicalTarget/$PATCH_ENTRY") continue
                    if (entry.isDirectory) {
                        outFile.mkdirs()
                    } else {
                        // Empty or broken files would replace working game files.
                        if (entry.size == 0L) {
                            callback?.onProgress(0, entryName)
                            continue
                        }
                        outFile.parentFile?.mkdirs()
                        var written = 0L
                        zf.getInputStream(entry).use { input ->
                            val head = ByteArray(UNITY_MAGIC.size)
                            var headLen = 0
                            if (entryName.endsWith(".unity3d", ignoreCase = true)) {
                                while (headLen < head.size) {
                                    val n = input.read(head, headLen, head.size - headLen)
                                    if (n < 0) break
                                    headLen += n
                                }
                                if (headLen < head.size || !head.contentEquals(UNITY_MAGIC)) return@use
                            }
                            FileOutputStream(outFile).use { out ->
                                if (headLen > 0) {
                                    out.write(head, 0, headLen)
                                    written += headLen
                                    totalUncompressed += headLen
                                }
                                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                                var read = input.read(buffer)
                                while (read > 0) {
                                    totalUncompressed += read
                                    if (totalUncompressed > maxTotalUncompressed) {
                                        throw SecurityException("Zip exceeds maximum uncompressed size")
                                    }
                                    out.write(buffer, 0, read)
                                    written += read
                                    read = input.read(buffer)
                                }
                            }
                        }
                        if (written > 0L && entry.size >= 0L && written != entry.size) {
                            throw IllegalStateException(
                                "Incomplete entry '$entryName': expected ${entry.size} bytes, wrote $written"
                            )
                        }
                    }
                    val percent = ((index * 100L) / totalEntries).toInt().coerceIn(0, 100)
                    callback?.onProgress(percent, entryName)
                }
            }
            callback?.onComplete()
        } catch (e: Exception) {
            callback?.onError(e.message ?: "Unknown error")
        }
    }

    override fun deleteFolder(path: String): Boolean {
        return runCatching {
            GameScope.requireGame(path)
            val file = File(path).canonicalFile
            GameScope.requireGame(file.path)
            !file.exists() || deleteRecursively(file)
        }.getOrDefault(false)
    }

    override fun copyFiles(srcs: Array<String>, dsts: Array<String>): BooleanArray {
        require(srcs.size == dsts.size) { "Mismatched copy lists" }
        (srcs + dsts).forEach { GameScope.requireGameOrBackup(it) }
        return BooleanArray(srcs.size) { i -> scopedCopy(File(srcs[i]), File(dsts[i])) }
    }

    override fun fileFingerprints(paths: Array<String>): Array<String> =
        Array(paths.size) { gameFingerprint(File(paths[it])) }

    override fun getUid(): Int = Process.myUid()

    override fun probe(dir: String): Boolean = runCatching {
        val root = File(dir)
        if (!root.isDirectory) return@runCatching false
        val file = File.createTempFile(".bangbang-probe-", ".tmp", root)
        val verified = try {
            file.writeText("ok")
            file.readText() == "ok"
        } finally {
            file.delete()
        }
        verified && !file.exists()
    }.getOrDefault(false)

    override fun isRunning(pkg: String): Boolean {
        require(pkg in SupportedGames.packages) { "Unsupported package" }
        val ps = ProcessBuilder("ps", "-A", "-o", "NAME").redirectErrorStream(true).start()
        val names = ps.inputStream.bufferedReader().readLines().map { it.trim() }
        // Never guess "stopped" when the process list could not be read.
        check(ps.waitFor() == 0 && names.size > 1) { "Could not read the process list" }
        // Helper processes are named "<package>:<name>".
        return names.any { it == pkg || it.startsWith("$pkg:") }
    }

    override fun stopApp(pkg: String): Boolean {
        if (!isRunning(pkg)) return true
        ProcessBuilder("am", "force-stop", pkg).redirectErrorStream(true).start().run {
            inputStream.readBytes()
            waitFor()
        }
        repeat(20) {
            if (!isRunning(pkg)) return true
            Thread.sleep(250)
        }
        return false
    }

    override fun destroy() {
        Process.killProcess(Process.myPid())
    }

    private fun deleteRecursively(file: File): Boolean {
        if (file.isDirectory) {
            file.listFiles()?.forEach { deleteRecursively(it) }
        }
        return file.delete()
    }
}

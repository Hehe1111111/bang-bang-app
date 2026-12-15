package app.bangbang.engine

import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.Process
import android.provider.Settings
import app.bangbang.shizuku.IUnzipService
import app.bangbang.shizuku.ShizukuManager
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.TimeUnit
import java.util.zip.ZipFile
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.Request

data class GameTarget(
    val packageName: String,
    val assetsDir: File,
    val dataDir: File
)

sealed interface ExtractionStrategy {
    suspend fun unzip(source: File, target: File)
    suspend fun deleteFolder(path: File)
    suspend fun deleteFiles(paths: List<File>)
    /** Copies src to dst (parents created, dst overwritten); false when src is missing. */
    suspend fun copyFiles(pairs: List<Pair<File, File>>): List<Boolean>
}

private val UNITY_MAGIC = "UnityFS".toByteArray(Charsets.US_ASCII)

class DirectStrategy : ExtractionStrategy {
    override suspend fun unzip(source: File, target: File) = withContext(Dispatchers.IO) {
        if (!source.isFile || source.length() <= 0L) {
            throw IllegalStateException("Source file not found or empty")
        }
        target.mkdirs()
        val canonicalTarget = target.canonicalPath
        val maxEntries = 10_000
        val maxTotalUncompressed = 512L * 1024 * 1024 // 512 MB
        var entries = 0
        var totalUncompressed = 0L
        // ZipFile reads the central directory first, so a truncated or
        // incomplete archive fails here instead of extracting a partial set.
        ZipFile(source).use { zf ->
            val archiveEntries = zf.entries()
            while (archiveEntries.hasMoreElements()) {
                val entry = archiveEntries.nextElement()
                entries++
                if (entries > maxEntries) {
                    throw SecurityException("Too many zip entries")
                }
                val entryName = entry.name
                if (entryName.contains("..") || entryName.startsWith("/") ||
                    entryName.startsWith("\\") || File(entryName).isAbsolute
                ) {
                    throw SecurityException("Illegal zip entry: $entryName")
                }
                val outFile = File(target, entryName).canonicalFile
                if (!outFile.path.startsWith(canonicalTarget + File.separator) &&
                    outFile.path != canonicalTarget
                ) {
                    throw SecurityException("Zip entry '$entryName' attempts path traversal")
                }
                if (entry.isDirectory) {
                    outFile.mkdirs()
                    continue
                }
                // Empty or broken files from community packages would replace
                // working game files, so they are skipped instead.
                if (entry.size == 0L) continue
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
        }
    }

    override suspend fun deleteFolder(path: File) {
        withContext(Dispatchers.IO) { path.deleteRecursively() }
    }

    override suspend fun deleteFiles(paths: List<File>) {
        withContext(Dispatchers.IO) {
            paths.forEach { path -> runCatching { if (path.exists()) path.delete() } }
        }
    }

    override suspend fun copyFiles(pairs: List<Pair<File, File>>): List<Boolean> =
        withContext(Dispatchers.IO) {
            pairs.map { (src, dst) ->
                if (!src.isFile) return@map false
                dst.parentFile?.mkdirs()
                src.copyTo(dst, overwrite = true)
                true
            }
        }
}

class ShizukuStrategy(
    private val awaitService: suspend () -> IUnzipService
) : ExtractionStrategy {

    override suspend fun unzip(source: File, target: File) {
        val service = awaitService()
        val done = CompletableDeferred<Result<Unit>>()
        val callback = object : app.bangbang.shizuku.IUnzipCallback.Stub() {
            override fun onProgress(progress: Int, currentFile: String?) {}
            override fun onComplete() { done.complete(Result.success(Unit)) }
            override fun onError(message: String?) {
                done.complete(Result.failure(IllegalStateException(message ?: "unzip failed")))
            }
        }
        // A synchronous binder call: keep it off the main thread.
        withContext(Dispatchers.IO) {
            service.unzip(source.absolutePath, target.absolutePath, callback)
        }
        val result = withTimeoutOrNull(300_000L) {
            done.await()
        } ?: throw IllegalStateException("Shizuku unzip timed out")
        result.getOrThrow()
    }

    override suspend fun deleteFolder(path: File) {
        withTimeoutOrNull(60_000L) {
            withContext(Dispatchers.IO) { awaitService().deleteFolder(path.absolutePath) }
        } ?: throw IllegalStateException("Shizuku delete timed out")
    }

    override suspend fun deleteFiles(paths: List<File>) {
        withTimeoutOrNull(60_000L) {
            val service = awaitService()
            withContext(Dispatchers.IO) {
                paths.forEach { path -> runCatching { service.deleteFolder(path.absolutePath) } }
            }
        } ?: throw IllegalStateException("Shizuku delete timed out")
    }

    override suspend fun copyFiles(pairs: List<Pair<File, File>>): List<Boolean> {
        if (pairs.isEmpty()) return emptyList()
        return withTimeoutOrNull(120_000L) {
            val service = awaitService()
            withContext(Dispatchers.IO) {
                service.copyFiles(
                    pairs.map { it.first.absolutePath }.toTypedArray(),
                    pairs.map { it.second.absolutePath }.toTypedArray()
                ).toList()
            }
        } ?: throw IllegalStateException("Shizuku copy timed out")
    }
}

object GameEngine {

    @Volatile
    private var appContext: Context? = null

    private val client = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(120, TimeUnit.SECONDS)
        .build()

    fun init(context: Context) {
        appContext = context.applicationContext
        ShizukuManager.init(context)
    }

    private fun strategy(): ExtractionStrategy =
        if (ShizukuManager.isBound) {
            ShizukuStrategy { ShizukuManager.awaitService() }
        } else {
            DirectStrategy()
        }

    fun findGame(): GameTarget? {
        val ctx = appContext ?: return null
        val pm = ctx.packageManager
        for (pkg in SupportedGames.packages) {
            val info = runCatching { pm.getApplicationInfo(pkg, 0) }.getOrNull() ?: continue
            val assets = File("/storage/emulated/0/Android/data/$pkg/files/dragon2017/assets")
            val data = File(info.dataDir, "files/dragon2017/assets")
            return GameTarget(pkg, assets, data)
        }
        return null
    }

    /** SHA-1 over "blob <size>\\0<content>": the id Git gives the file in its source repo. */
    private fun gitBlobSha(file: File): String {
        val md = java.security.MessageDigest.getInstance("SHA-1")
        md.update("blob ${file.length()}\u0000".toByteArray())
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                md.update(buffer, 0, read)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /** Downloads [url]. When [blobSha] is set the file must match it exactly. */
    suspend fun downloadFile(
        url: String,
        dest: File,
        blobSha: String? = null
    ): Boolean = withContext(Dispatchers.IO) {
        if (dest.exists() && dest.length() > 0) {
            // Validate zip signature if it looks like a zip
            if (runCatching {
                    FileInputStream(dest).use { fis ->
                        val sig = ByteArray(4)
                        if (fis.read(sig) != 4) return@runCatching false
                        sig[0] == 0x50.toByte() && sig[1] == 0x4B.toByte()
                    }
                }.getOrDefault(false) && (blobSha == null || gitBlobSha(dest) == blobSha)) {
                return@withContext true
            } else if (dest.length() > 0) {
                // Try to re-download if invalid
            }
        }
        runCatching {
            val request = Request.Builder().url(url).build()
            client.newCall(request).execute().use { response ->
                check(response.isSuccessful) { "HTTP ${response.code}" }

                val body = response.body
                    ?: throw IllegalStateException("Response body is null")

                val contentLength = body.contentLength()
                if (contentLength > 0 && contentLength > 200L * 1024 * 1024) {
                    throw IllegalStateException("File too large")
                }
                dest.parentFile?.mkdirs()
                val tmpFile = File(dest.parent, "${dest.name}.tmp")

                try {
                    FileOutputStream(tmpFile).use { output ->
                        body.byteStream().use { input ->
                            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                            var total: Long = 0
                            var read = input.read(buffer)
                            while (read > 0) {
                                total += read
                                if (total > 200L * 1024 * 1024) {
                                    throw IllegalStateException("File too large")
                                }
                                output.write(buffer, 0, read)
                                read = input.read(buffer)
                            }
                        }
                    }
                    if (contentLength > 0 && tmpFile.length() != contentLength) {
                        tmpFile.delete()
                        throw IllegalStateException(
                            "Incomplete download: expected $contentLength bytes, got ${tmpFile.length()}"
                        )
                    }
                    if (tmpFile.length() == 0L) {
                        tmpFile.delete()
                        throw IllegalStateException("Downloaded file is empty")
                    }
                    // Validate zip signature
                    val validZip = FileInputStream(tmpFile).use { fis ->
                        val sig = ByteArray(4)
                        if (fis.read(sig) != 4) return@use false
                        sig[0] == 0x50.toByte() && sig[1] == 0x4B.toByte()
                    }
                    if (!validZip) {
                        tmpFile.delete()
                        throw IllegalStateException("Downloaded file is not a valid zip")
                    }
                    if (blobSha != null && gitBlobSha(tmpFile) != blobSha) {
                        throw IllegalStateException("Package does not match the catalog checksum")
                    }
                    if (dest.exists()) dest.delete()
                    check(tmpFile.renameTo(dest)) { "Could not store the download" }
                } catch (e: Exception) {
                    tmpFile.delete()
                    throw e
                }
            }
        }.getOrThrow()
        true
    }

    /** False when it cannot be known, which is only the case without Shizuku. */
    suspend fun gameRunning(): Boolean = withContext(Dispatchers.IO) {
        val pkg = findGame()?.packageName ?: return@withContext false
        if (!ShizukuManager.isBound) return@withContext false
        ShizukuManager.awaitService().isRunning(pkg)
    }

    suspend fun stopGame(): Boolean = withContext(Dispatchers.IO) {
        val pkg = findGame()?.packageName ?: return@withContext true
        if (!ShizukuManager.isBound) return@withContext true
        ShizukuManager.awaitService().stopApp(pkg)
    }

    /** Last line of defence: no game file is ever touched while the game is alive. */
    private suspend fun requireGameStopped() =
        check(!gameRunning()) { "Mobile Legends is open. Close it and try again" }

    fun openGame(): Boolean {
        val ctx = appContext ?: return false
        val intent = findGame()?.let { ctx.packageManager.getLaunchIntentForPackage(it.packageName) }
            ?: return false
        ctx.startActivity(intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
        return true
    }

    suspend fun unzip(source: File, target: File) {
        requireGameStopped()
        strategy().unzip(source, target)
    }

    suspend fun deleteFolder(path: File) {
        requireGameStopped()
        strategy().deleteFolder(path)
    }

    suspend fun deleteFiles(paths: List<File>) {
        requireGameStopped()
        strategy().deleteFiles(paths)
    }

    suspend fun copyFiles(pairs: List<Pair<File, File>>): List<Boolean> {
        requireGameStopped()
        return strategy().copyFiles(pairs)
    }

    fun listZipEntries(zip: File): List<Pair<String, Long>> {
        if (!zip.isFile || zip.length() <= 0L) return emptyList()
        return runCatching {
            ZipFile(zip).use { zf ->
                val result = mutableListOf<Pair<String, Long>>()
                val entries = zf.entries()
                var count = 0
                while (entries.hasMoreElements()) {
                    val entry = entries.nextElement()
                    count++
                    if (count > 10_000) break
                    if (entry.isDirectory) continue
                    result.add(entry.name to entry.size)
                }
                result
            }
        }.getOrDefault(emptyList())
    }

    suspend fun clearRepairMarkers(game: GameTarget) {
        val configDir = game.dataDir.parentFile ?: game.dataDir
        val markers = listOf(
            File(game.assetsDir.parentFile ?: game.dataDir, "config.ini"),
            File(configDir, "dragon2017/config.ini"),
            File(game.dataDir, "config.ini")
        ).filter { it.exists() }
        if (markers.isNotEmpty()) deleteFiles(markers)
    }

    fun storageGranted(): Boolean {
        val ctx = appContext ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            ctx.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                android.content.pm.PackageManager.PERMISSION_GRANTED
        }
    }

    fun openStorageSettings() {
        val ctx = appContext ?: return

        val directIntent = android.content.Intent(
            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION
        )
            .setData(android.net.Uri.parse("package:${ctx.packageName}"))
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)

        val listIntent = android.content.Intent(
            Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION
        ).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)

        val appInfoIntent = android.content.Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS
        )
            .setData(android.net.Uri.parse("package:${ctx.packageName}"))
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)

        val pm = ctx.packageManager
        when {
            directIntent.resolveActivity(pm) != null ->
                runCatching { ctx.startActivity(directIntent) }
                    .onFailure { runCatching { ctx.startActivity(listIntent) }
                        .onFailure { ctx.startActivity(appInfoIntent) } }
            listIntent.resolveActivity(pm) != null ->
                runCatching { ctx.startActivity(listIntent) }
                    .onFailure { ctx.startActivity(appInfoIntent) }
            else ->
                runCatching { ctx.startActivity(appInfoIntent) }
        }
    }
}

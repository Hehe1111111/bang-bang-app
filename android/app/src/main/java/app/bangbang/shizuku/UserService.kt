package app.bangbang.shizuku

import android.os.Process
import app.bangbang.engine.GameScope
import app.bangbang.engine.gameFingerprint
import app.bangbang.engine.scopedCopy
import app.bangbang.engine.SupportedGames
import java.io.File

/**
 * Runs inside the Shizuku (or root) server process with elevated privileges,
 * so the app can check, copy and delete files in folders owned by other apps
 * (the MLBB data folder) that the normal app process cannot reach.
 *
 * This is NOT an Android Service. Shizuku starts a bare process with
 * app_process, creates this class through its no-arg constructor and casts the
 * result to IBinder, so it has to be the binder itself.
 */
class UserService : IGameFileService.Stub() {

    override fun deleteFile(path: String): Boolean {
        return runCatching {
            GameScope.requireGame(path)
            val file = File(path).canonicalFile
            GameScope.requireGame(file.path)
            !file.exists() || file.isFile && file.delete()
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
}

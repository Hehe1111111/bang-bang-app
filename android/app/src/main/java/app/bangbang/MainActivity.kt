package app.bangbang

import app.bangbang.engine.GameTarget
import app.bangbang.engine.GameEngine
import app.bangbang.shizuku.ShizukuManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class MainActivity : FlutterActivity() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    /** Reports foreground and Shizuku status changes to the current Flutter engine. */
    private var lifecycleChannel: EventChannel? = null
    private var lifecycleEventSink: EventChannel.EventSink? = null
    private val shizukuListener: () -> Unit = { lifecycleEventSink?.success("shizuku") }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.bangbang/lifecycle"
        )
        lifecycleChannel = channel
        channel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                lifecycleEventSink = events
                // Shizuku can finish connecting between Flutter's first status read and subscription.
                events?.success("shizuku")
            }
            override fun onCancel(arguments: Any?) {
                lifecycleEventSink = null
            }
        })
        ShizukuManager.addListener(shizukuListener)
        GameEngine.init(applicationContext)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.bangbang/engine"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "findGame" -> scope.launch {
                    runCatching { GameEngine.findGame() }
                        .onSuccess { result.success(gameToMap(it)) }
                        .onFailure { result.error("ENGINE", it.message, null) }
                }

                "storageGranted" -> result.success(GameEngine.storageGranted())

                "openStorageSettings" -> {
                    GameEngine.openStorageSettings()
                    result.success(true)
                }

                "shizukuStatus" -> result.success(
                    listOf(ShizukuManager.state.wireName, ShizukuManager.detail)
                )

                "requestShizukuPermission" -> {
                    ShizukuManager.requestPermission()
                    result.success(true)
                }

                "openShizuku" -> result.success(ShizukuManager.open())

                "bindShizuku" -> {
                    ShizukuManager.refresh()
                    result.success(true)
                }

                "downloadFile" -> scope.launch {
                    val url = call.argument<String>("url") ?: ""
                    val path = call.argument<String>("path") ?: ""
                    if (url.isBlank() || path.isBlank()) {
                        result.error("ARGS", "url and path are required", null)
                        return@launch
                    }
                    runCatching {
                        GameEngine.downloadFile(
                            url, File(path),
                            blobSha = call.argument<String>("blobSha"),
                            size = call.argument<Number>("size")?.toLong()
                        )
                    }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("DOWNLOAD", it.message, null) }
                }

                "unzip" -> scope.launch {
                    val source = call.argument<String>("source") ?: ""
                    val target = call.argument<String>("target") ?: ""
                    if (source.isBlank() || target.isBlank()) {
                        result.error("ARGS", "source and target are required", null)
                        return@launch
                    }
                    runCatching { GameEngine.unzip(File(source), File(target)) }
                        .onSuccess { result.success(true) }
                        .onFailure { result.error("UNZIP", it.message, null) }
                }

                "deleteFolder" -> scope.launch {
                    val path = call.argument<String>("path") ?: ""
                    if (path.isBlank()) {
                        result.error("ARGS", "path is required", null)
                        return@launch
                    }
                    runCatching { GameEngine.deleteFolder(File(path)) }
                        .onSuccess { result.success(true) }
                        .onFailure { result.error("DELETE", it.message, null) }
                }

                "deleteFiles" -> scope.launch {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    if (paths.isEmpty()) {
                        result.success(true)
                        return@launch
                    }
                    runCatching { GameEngine.deleteFiles(paths.map(::File)) }
                        .onSuccess { result.success(true) }
                        .onFailure { result.error("DELETE", it.message, null) }
                }

                "copyFiles" -> scope.launch {
                    val src = call.argument<List<String>>("src") ?: emptyList()
                    val dst = call.argument<List<String>>("dst") ?: emptyList()
                    if (src.size != dst.size) {
                        result.error("ARGS", "src and dst must match", null)
                        return@launch
                    }
                    if (src.isEmpty()) {
                        result.success(emptyList<Boolean>())
                        return@launch
                    }
                    runCatching {
                        GameEngine.copyFiles(src.indices.map { File(src[it]) to File(dst[it]) })
                    }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("COPY", it.message, null) }
                }

                "stageSkin" -> scope.launch {
                    val zip = File(call.argument<String>("zip").orEmpty())
                    val target = File(call.argument<String>("target").orEmpty())
                    val files = call.argument<List<String>>("files")?.toSet()
                    runCatching { GameEngine.stageSkin(zip, target, files) }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("ZIP", it.message, null) }
                }

                "fileFingerprints" -> scope.launch {
                    val paths = call.argument<List<String>>("paths").orEmpty()
                    runCatching { GameEngine.fileFingerprints(paths.map(::File)) }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("FILES", it.message, null) }
                }

                "patchAtlas" -> scope.launch {
                    val original = File(call.argument<String>("original").orEmpty())
                    val output = File(call.argument<String>("output").orEmpty())
                    val runs = call.argument<List<List<Map<String, Any>>>>("runs").orEmpty()
                    runCatching { GameEngine.patchAtlas(original, output, runs) }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("PATCH", it.message, null) }
                }

                "listZipEntries" -> scope.launch {
                    val path = call.argument<String>("path") ?: ""
                    if (path.isBlank()) {
                        result.error("ARGS", "path is required", null)
                        return@launch
                    }
                    runCatching {
                        GameEngine.listZipEntries(File(path))
                            .map { listOf<Any>(it.first, it.second) }
                    }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("ZIP", it.message, null) }
                }

                "clearRepairMarkers" -> scope.launch {
                    val assetsDir = call.argument<String>("assetsDir") ?: ""
                    val dataDir = call.argument<String>("dataDir") ?: ""
                    if (assetsDir.isBlank() || dataDir.isBlank()) {
                        result.error("ARGS", "assetsDir and dataDir are required", null)
                        return@launch
                    }
                    runCatching {
                        GameEngine.clearRepairMarkers(
                            GameTarget(
                                packageName = "",
                                assetsDir = File(assetsDir),
                                dataDir = File(dataDir)
                            )
                        )
                    }
                        .onSuccess { result.success(true) }
                        .onFailure { result.error("MARKERS", it.message, null) }
                }

                "gameRunning" -> scope.launch {
                    runCatching { GameEngine.gameRunning() }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("GAME", it.message, null) }
                }

                "stopGame" -> scope.launch {
                    runCatching { GameEngine.stopGame() }
                        .onSuccess { result.success(it) }
                        .onFailure { result.error("GAME", it.message, null) }
                }

                "openGame" -> result.success(runCatching { GameEngine.openGame() }.getOrDefault(false))

                "appVersion" -> result.success(BuildConfig.VERSION_NAME)

                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        ShizukuManager.refresh()
        // Tell Flutter the app is in foreground so it can re-check storage/env.
        lifecycleEventSink?.success("resume")
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ShizukuManager.removeListener(shizukuListener)
        lifecycleChannel?.setStreamHandler(null)
        lifecycleChannel = null
        lifecycleEventSink = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun gameToMap(game: GameTarget?): Map<String, String>? =
        game?.let {
            mapOf(
                "packageName" to it.packageName,
                "assetsDir" to it.assetsDir.absolutePath,
                "dataDir" to it.dataDir.absolutePath
            )
        }
}

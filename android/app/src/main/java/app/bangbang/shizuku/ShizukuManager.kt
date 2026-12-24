package app.bangbang.shizuku

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.util.Log
import app.bangbang.BuildConfig
import app.bangbang.engine.GameEngine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import rikka.shizuku.Shizuku
import rikka.shizuku.ShizukuProvider

/** Owns the Shizuku connection on the main thread. */
object ShizukuManager {
    private const val TAG = "BangBangShizuku"
    private const val PACKAGE = "moe.shizuku.privileged.api"
    private const val FIRST_REQUEST_CODE = 1001
    private const val PERMISSION_TIMEOUT_MS = 30_000L
    // Shizuku 13.6.0 lists no apps under "Authorized applications" on Android 17 (API 37),
    // so the prompt behind Allow is the only way in there (RikkaApps/Shizuku issue 2095).
    private const val BROKEN_APP_LIST_API = 37
    // The server allows 30 seconds for the user service process to start.
    private const val BIND_TIMEOUT_MS = 32_000L
    private const val ATTEMPTS = 2

    enum class State(val wireName: String) {
        NOT_INSTALLED("not_installed"), STOPPED("stopped"), WAITING("waiting"),
        NO_PERMISSION("no_permission"), BLOCKED("blocked"), CONNECTING("connecting"),
        BOUND("bound"), FAILED("failed")
    }

    var state = State.WAITING
        private set
    var detail = ""
        private set
    private val listeners = mutableSetOf<() -> Unit>()
    fun addListener(listener: () -> Unit) { listeners.add(listener) }
    fun removeListener(listener: () -> Unit) { listeners.remove(listener) }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var app: Context
    private lateinit var args: Shizuku.UserServiceArgs
    @Volatile private var serverBinder: IBinder? = null
    private var nextPermissionCode = FIRST_REQUEST_CODE
    private var permissionRequestCode: Int? = null
    private var permissionTimeout: Job? = null
    private var connecting: Job? = null
    private var waiting: Job? = null
    private var connection: ServiceConnection? = null
    private var registeredConnection: ServiceConnection? = null
    private var deathRecipient: IBinder.DeathRecipient? = null
    private var pending = CompletableDeferred<IGameFileService>()
    @Volatile private var service: IGameFileService? = null

    private val isBound: Boolean get() = service?.asBinder()?.isBinderAlive == true
    val shouldUseService: Boolean get() = readyServer() != null && runCatching {
        !Shizuku.isPreV11() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
    }.getOrDefault(false)

    private fun readyServer(): IBinder? = serverBinder?.takeIf {
        Shizuku.getBinder() === it && it.isBinderAlive
    }

    private fun set(next: State, why: String) {
        if (state == next && detail == why) return
        state = next
        detail = why
        Log.i(TAG, "state=$next $why")
        listeners.toList().forEach { it() }
    }

    fun init(context: Context) {
        if (::app.isInitialized) return
        app = context.applicationContext
        args = Shizuku.UserServiceArgs(ComponentName(app.packageName, UserService::class.java.name))
            .processNameSuffix("service")
            .daemon(false)
            .debuggable(BuildConfig.DEBUG)
            .version(BuildConfig.VERSION_CODE)
        // These listeners belong to the application process, including across Activity recreation.
        Shizuku.addBinderDeadListener { refresh() }
        Shizuku.addRequestPermissionResultListener { code, grantResult ->
            if (code == permissionRequestCode) {
                finishPermissionRequest()
                refresh(permissionDenied = grantResult != PackageManager.PERMISSION_GRANTED)
            }
        }
        Shizuku.addBinderReceivedListenerSticky {
            val received = Shizuku.getBinder()
            if (received != null && received.pingBinder()) {
                if (serverBinder !== received) {
                    finishPermissionRequest()
                    reset("Shizuku restarted")
                    serverBinder = received
                }
                refresh()
            }
        }
        refresh()
    }

    /** Forks can install under another package, so ask who owns Shizuku's permission. */
    private fun managerPackage(): String = runCatching {
        app.packageManager.getPermissionInfo(ShizukuProvider.PERMISSION, 0).packageName
    }.getOrNull() ?: PACKAGE

    private fun unavailable(confirmedStopped: Boolean = false) {
        val installed = runCatching { app.packageManager.getApplicationInfo(managerPackage(), 0) }.isSuccess
        if (!installed) {
            waiting?.cancel()
            set(State.NOT_INSTALLED, "Install Shizuku and start its service.")
        } else if (confirmedStopped) {
            waiting?.cancel()
            set(State.STOPPED, "Shizuku stopped. Open Shizuku to start it again.")
        } else if (waiting?.isActive != true &&
            (state != State.STOPPED || Shizuku.pingBinder())) {
            set(State.WAITING, "Waiting for the Shizuku binder. Open Shizuku to check its status.")
            waiting = scope.launch {
                delay(4_000)
                if (readyServer() == null) {
                    if (Shizuku.pingBinder()) {
                        set(State.WAITING, "Shizuku has not finished connecting. Check it in Shizuku, then retry.")
                    } else {
                        set(State.STOPPED, "Open Shizuku to start its service, then return here.")
                    }
                }
            }
        }
    }

    fun open(): Boolean {
        val intent = app.packageManager.getLaunchIntentForPackage(managerPackage()) ?: return false
        return runCatching { app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess
    }

    fun refresh() = refresh(permissionDenied = false)

    private fun refresh(permissionDenied: Boolean) {
        if (!::app.isInitialized) return
        val server = readyServer()
        if (server == null) {
            val lostServer = serverBinder != null
            if (lostServer) {
                serverBinder = null
                finishPermissionRequest()
                reset("Shizuku stopped")
            }
            unavailable(confirmedStopped = lostServer && !Shizuku.pingBinder())
            return
        }
        waiting?.cancel()
        runCatching {
            when {
                Shizuku.isPreV11() -> set(State.FAILED, "Shizuku v11 or later is required. Update and restart Shizuku.")
                Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED -> {
                    if (connection != null || connecting?.isActive == true) reset("Shizuku permission lost")
                    if (Shizuku.shouldShowRequestPermissionRationale()) {
                        finishPermissionRequest()
                        set(State.BLOCKED, if (Build.VERSION.SDK_INT >= BROKEN_APP_LIST_API)
                            "Allow Bang Bang in Shizuku > Authorized applications. If that list is empty, update Shizuku (13.6.0 cannot list apps on Android 17)."
                        else "Allow Bang Bang in Shizuku > Authorized applications.")
                    } else if (permissionTimeout != null) {
                        set(State.NO_PERMISSION, "Respond to the permission prompt from Shizuku.")
                    } else if (permissionDenied) {
                        set(State.NO_PERMISSION, "Shizuku permission was denied. Tap Allow to try again.")
                    } else {
                        set(State.NO_PERMISSION, if (Build.VERSION.SDK_INT >= BROKEN_APP_LIST_API)
                            "Tap Allow and accept Shizuku's prompt. Bang Bang may not show in Shizuku's app list on Android 17."
                        else "Allow Bang Bang to use Shizuku.")
                    }
                }
                else -> {
                    finishPermissionRequest()
                    if (!isBound && connecting?.isActive != true) startBinding(server)
                }
            }
        }.onFailure {
            if (readyServer() !== server) refresh()
            else {
                finishPermissionRequest()
                reset("Could not check Shizuku permission")
                set(State.FAILED, it.message ?: "Could not check Shizuku permission")
            }
        }
    }

    fun requestPermission() {
        refresh()
        if (state != State.NO_PERMISSION || permissionTimeout != null) return
        val server = readyServer() ?: return
        val code = nextPermissionCode++
        permissionRequestCode = code
        runCatching { Shizuku.requestPermission(code) }.onSuccess {
            if (permissionRequestCode == code) {
                set(State.NO_PERMISSION, "Respond to the permission prompt from Shizuku.")
                permissionTimeout = scope.launch {
                    delay(PERMISSION_TIMEOUT_MS)
                    // Allow retry while still accepting a late response from this prompt.
                    permissionTimeout = null
                    refresh()
                }
            }
        }.onFailure {
            finishPermissionRequest()
            if (readyServer() !== server) refresh()
            else set(State.NO_PERMISSION, "Could not request Shizuku permission. Tap Allow to try again.")
        }
    }

    private fun finishPermissionRequest() {
        permissionRequestCode = null
        permissionTimeout?.cancel()
        permissionTimeout = null
    }

    private fun clearConnection() {
        connection = null
        val binder = service?.asBinder()
        service = null
        deathRecipient?.let { runCatching { binder?.unlinkToDeath(it, 0) } }
        deathRecipient = null
    }

    private fun detachUserService() {
        val old = registeredConnection ?: return
        runCatching { Shizuku.unbindUserService(args, old, false) }
            .onSuccess { registeredConnection = null }
            .onFailure { Log.w(TAG, "Could not detach Shizuku user service callback", it) }
    }

    private fun reset(reason: String) {
        connecting?.cancel()
        connecting = null
        clearConnection()
        pending.completeExceptionally(IllegalStateException(reason))
        pending = CompletableDeferred()
    }

    private fun startBinding(server: IBinder) {
        clearConnection()
        if (pending.isCompleted) pending = CompletableDeferred()
        connecting = scope.launch {
            var reason = "Shizuku user service did not respond"
            for (attempt in 1..ATTEMPTS) {
                if (readyServer() !== server) break
                detachUserService()
                val result = CompletableDeferred<IBinder?>()
                var disconnected = false
                val candidate = object : ServiceConnection {
                    override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                        result.complete(binder)
                    }

                    override fun onServiceDisconnected(name: ComponentName?) {
                        disconnected = true
                        result.complete(null)
                        val closedConnection = this
                        scope.launch {
                            if (connection === closedConnection && service != null) serviceDied()
                        }
                    }
                }
                connection = candidate
                registeredConnection = candidate
                set(State.CONNECTING, "Connecting to Shizuku ($attempt/$ATTEMPTS)")
                try {
                    Shizuku.bindUserService(args, candidate)
                    val binder = withTimeoutOrNull(BIND_TIMEOUT_MS) {
                        result.await() ?: error("Shizuku user service disconnected during startup")
                    } ?: error("Shizuku user service did not respond")
                    check(readyServer() === server) { "Shizuku restarted during startup" }
                    check(!disconnected && binder.isBinderAlive) { "Shizuku user service disconnected during startup" }
                    val death = IBinder.DeathRecipient {
                        scope.launch { if (connection === candidate) serviceDied() }
                    }
                    binder.linkToDeath(death, 0)
                    deathRecipient = death
                    val bound = IGameFileService.Stub.asInterface(binder)
                    service = bound
                    pending.complete(bound)
                    set(State.BOUND, "Connected")
                    scope.launch { verify(bound) }
                    return@launch
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    reason = e.message ?: "Could not start the Shizuku user service"
                    Log.w(TAG, "Bind attempt $attempt failed", e)
                    clearConnection()
                    if (e is SecurityException) break
                }
                if (attempt < ATTEMPTS) delay(attempt * 1_000L)
            }
            pending.completeExceptionally(IllegalStateException(reason))
            if (readyServer() === server) {
                set(State.FAILED, reason)
            } else {
                refresh()
            }
        }
        set(State.CONNECTING, "Connecting to Shizuku (1/$ATTEMPTS)")
    }

    private fun serviceDied() {
        reset("Shizuku user service stopped")
        refresh()
    }

    private suspend fun verify(bound: IGameFileService) {
        val detail = withContext(Dispatchers.IO) {
            runCatching {
                val dir = GameEngine.findGame()?.assetsDir
                    ?: app.getExternalFilesDir(null)
                val uid = bound.uid
                val ok = dir != null && runCatching { bound.probe(dir.path) }.getOrDefault(false)
                Log.i(TAG, "verified uid=$uid probe=$ok dir=$dir")
                val who = if (uid == 0) "root" else "shell"
                if (ok) "Connected as $who, write access verified"
                else "Connected as $who. If game writes fail, check Xiaomi USB debugging (Security settings) or Oppo/Realme Disable permission monitoring."
            }.onFailure { Log.w(TAG, "verify failed", it) }.getOrNull()
        }
        if (service === bound && isBound && readyServer() != null && detail != null) {
            set(State.BOUND, detail)
        }
    }

    suspend fun awaitService(): IGameFileService = withContext(Dispatchers.Main.immediate) {
        refresh()
        service?.takeIf { it.asBinder().isBinderAlive }?.let { return@withContext it }
        check(state == State.CONNECTING) { detail }
        val bound = pending.await()
        check(service === bound && isBound && readyServer() != null) { "Shizuku disconnected" }
        bound
    }
}

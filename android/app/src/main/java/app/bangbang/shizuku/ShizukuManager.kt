package app.bangbang.shizuku

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.IBinder
import android.util.Log
import app.bangbang.BuildConfig
import app.bangbang.engine.GameEngine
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

/** Owns the Shizuku connection on the main thread. */
object ShizukuManager {
    private const val TAG = "BangBangShizuku"
    private const val PACKAGE = "moe.shizuku.privileged.api"
    private const val REQUEST_CODE = 1001
    private const val BIND_TIMEOUT_MS = 15_000L
    private const val ATTEMPTS = 3

    enum class State(val wireName: String) {
        NOT_INSTALLED("not_installed"), STOPPED("stopped"), WAITING("waiting"),
        NO_PERMISSION("no_permission"), BLOCKED("blocked"), CONNECTING("connecting"),
        BOUND("bound"), FAILED("failed")
    }

    var state = State.WAITING
        private set
    var detail = ""
        private set
    var onChange: (() -> Unit)? = null

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var app: Context
    private lateinit var args: Shizuku.UserServiceArgs
    private var serverBinder: IBinder? = null
    private var connecting: Job? = null
    private var waiting: Job? = null
    private var connection: ServiceConnection? = null
    private var deathRecipient: IBinder.DeathRecipient? = null
    private var pending = CompletableDeferred<IUnzipService>()
    @Volatile private var service: IUnzipService? = null

    val isBound: Boolean get() = service?.asBinder()?.isBinderAlive == true
    val shouldUseService: Boolean get() = isBound || Shizuku.pingBinder() && runCatching {
        !Shizuku.isPreV11() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
    }.getOrDefault(false)

    private fun set(next: State, why: String) {
        if (state == next && detail == why) return
        state = next
        detail = why
        Log.i(TAG, "state=$next $why")
        onChange?.invoke()
    }

    fun init(context: Context) {
        if (::app.isInitialized) return
        app = context.applicationContext
        args = Shizuku.UserServiceArgs(ComponentName(app.packageName, UserService::class.java.name))
            .processNameSuffix("service")
            .daemon(false)
            .debuggable(BuildConfig.DEBUG)
            .version(BuildConfig.VERSION_CODE)
        Shizuku.addBinderReceivedListenerSticky {
            scope.launch {
                val received = Shizuku.getBinder()
                if (serverBinder != null && serverBinder !== received) reset("Shizuku restarted")
                serverBinder = received
                refresh()
            }
        }
        Shizuku.addBinderDeadListener {
            scope.launch {
                if (!Shizuku.pingBinder()) {
                    serverBinder = null
                    reset("Shizuku stopped")
                    unavailable(confirmedStopped = true)
                }
            }
        }
        Shizuku.addRequestPermissionResultListener { code, _ ->
            if (code == REQUEST_CODE) scope.launch { refresh() }
        }
        refresh()
    }

    private fun unavailable(confirmedStopped: Boolean = false) {
        val installed = runCatching { app.packageManager.getApplicationInfo(PACKAGE, 0) }.isSuccess
        if (!installed) {
            waiting?.cancel()
            set(State.NOT_INSTALLED, "Install Shizuku and start its service.")
        } else if (confirmedStopped) {
            waiting?.cancel()
            set(State.STOPPED, "Shizuku stopped. Open Shizuku to start it again.")
        } else if (waiting?.isActive != true) {
            set(State.WAITING, "Waiting for the Shizuku binder. Open Shizuku to check its status.")
            waiting = scope.launch {
                delay(4_000)
                if (!Shizuku.pingBinder()) {
                    set(State.WAITING, "No binder received. Open Shizuku to check whether it is running, then retry.")
                }
            }
        }
    }

    fun open(): Boolean {
        val intent = app.packageManager.getLaunchIntentForPackage(PACKAGE) ?: return false
        return runCatching { app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess
    }

    fun refresh() {
        if (!::app.isInitialized) return
        if (!Shizuku.pingBinder()) {
            if (connection != null || connecting?.isActive == true) reset("Shizuku stopped")
            unavailable(confirmedStopped = state == State.STOPPED)
            return
        }
        waiting?.cancel()
        runCatching {
            when {
                Shizuku.getVersion() < 10 -> set(State.FAILED, "Shizuku server version is below 10. Update and restart Shizuku.")
                Shizuku.isPreV11() -> set(State.FAILED, "Shizuku v11 or later is required. Update and restart Shizuku.")
                Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED -> {
                    if (connection != null || connecting?.isActive == true) reset("Shizuku permission lost")
                    if (Shizuku.shouldShowRequestPermissionRationale()) {
                        set(State.BLOCKED, "Allow Bang Bang in Shizuku > Authorized applications.")
                    } else {
                        set(State.NO_PERMISSION, "Allow Bang Bang to use Shizuku.")
                    }
                }
                !isBound && connecting?.isActive != true -> startBinding()
                else -> Unit
            }
        }.onFailure {
            if (!Shizuku.pingBinder()) unavailable(confirmedStopped = true)
            else set(State.FAILED, it.message ?: "Could not check Shizuku")
        }
    }

    fun requestPermission() {
        refresh()
        if (state == State.NO_PERMISSION) {
            runCatching { Shizuku.requestPermission(REQUEST_CODE) }
                .onFailure { set(State.FAILED, it.message ?: "Could not request Shizuku permission") }
        }
    }

    private fun clearConnection() {
        val old = connection
        connection = null
        val binder = service?.asBinder()
        service = null
        deathRecipient?.let { runCatching { binder?.unlinkToDeath(it, 0) } }
        deathRecipient = null
        if (old != null && Shizuku.pingBinder()) {
            runCatching { Shizuku.unbindUserService(args, old, true) }
                .onFailure { Log.w(TAG, "Could not unbind user service", it) }
            // remove=true destroys the remote; remove=false clears the API's local callbacks.
            runCatching { Shizuku.unbindUserService(args, old, false) }
        }
    }

    private fun reset(reason: String) {
        connecting?.cancel()
        connecting = null
        clearConnection()
        pending.completeExceptionally(IllegalStateException(reason))
        pending = CompletableDeferred()
    }

    private fun startBinding() {
        clearConnection()
        if (pending.isCompleted) pending = CompletableDeferred()
        connecting = scope.launch {
            var reason = "User service did not respond within 15 seconds"
            for (attempt in 1..ATTEMPTS) {
                if (!Shizuku.pingBinder()) break
                val result = CompletableDeferred<IBinder?>()
                val candidate = object : ServiceConnection {
                    override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                        result.complete(binder)
                    }

                    override fun onServiceDisconnected(name: ComponentName?) {
                        result.complete(null)
                        val disconnected = this
                        scope.launch {
                            if (connection === disconnected && service != null) serviceDied()
                        }
                    }
                }
                connection = candidate
                set(State.CONNECTING, "Connecting to Shizuku ($attempt/$ATTEMPTS)")
                try {
                    Shizuku.bindUserService(args, candidate)
                    val binder = withTimeoutOrNull(BIND_TIMEOUT_MS) {
                        result.await() ?: error("Shizuku user service disconnected during startup")
                    } ?: error("Shizuku user service did not respond within 15 seconds")
                    check(binder.isBinderAlive) { "Shizuku returned a dead user service binder" }
                    val death = IBinder.DeathRecipient {
                        scope.launch { if (connection === candidate) serviceDied() }
                    }
                    binder.linkToDeath(death, 0)
                    deathRecipient = death
                    val bound = IUnzipService.Stub.asInterface(binder)
                    service = bound
                    pending.complete(bound)
                    set(State.BOUND, "Connected")
                    scope.launch { verify(bound) }
                    return@launch
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: Exception) {
                    reason = e.message ?: "Could not start the Shizuku user service"
                    Log.w(TAG, "Bind attempt $attempt failed", e)
                    clearConnection()
                }
                if (attempt < ATTEMPTS) delay(attempt * 1_000L)
            }
            pending.completeExceptionally(IllegalStateException(reason))
            if (Shizuku.pingBinder()) set(State.FAILED, "$reason after $ATTEMPTS attempts.")
            else unavailable(confirmedStopped = true)
        }
    }

    private fun serviceDied() {
        reset("Shizuku user service stopped")
        refresh()
    }

    private suspend fun verify(bound: IUnzipService) {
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
        if (service === bound && detail != null) set(State.BOUND, detail)
    }

    suspend fun awaitService(): IUnzipService = withContext(Dispatchers.Main.immediate) {
        refresh()
        service?.takeIf { it.asBinder().isBinderAlive }?.let { return@withContext it }
        check(state == State.CONNECTING) { detail }
        pending.await()
    }
}

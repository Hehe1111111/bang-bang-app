package app.bangbang.shizuku

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.IBinder
import android.util.Log
import app.bangbang.BuildConfig
import app.bangbang.engine.GameEngine
import java.util.concurrent.Executors
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import rikka.shizuku.Shizuku

/** Owns the Shizuku connection used for privileged file operations. */
object ShizukuManager {

    private const val TAG = "BangBangShizuku"
    private const val REQUEST_CODE = 1001
    private const val BIND_TIMEOUT_MS = 15_000L

    sealed class State {
        data object Unavailable : State()
        data object NoPermission : State()
        data object Idle : State()
        data object Bound : State()
        data object Failed : State()
    }

    @Volatile
    var state: State = State.Unavailable
        private set

    /** Human readable reason for the current state. */
    @Volatile
    var detail: String = ""
        private set

    /** Called on any thread whenever [state] changes. */
    @Volatile
    var onChange: (() -> Unit)? = null

    @Volatile
    private var service: IUnzipService? = null
    private var pending = CompletableDeferred<IUnzipService>()
    private var listening = false
    private val worker = Executors.newSingleThreadExecutor()

    val isBound: Boolean get() = service?.asBinder()?.pingBinder() == true

    private fun set(next: State, why: String) {
        state = next
        detail = why
        Log.i(TAG, "state=$next $why")
        onChange?.invoke()
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            if (binder == null || !binder.pingBinder()) {
                set(State.Failed, "Shizuku returned a dead service")
                return
            }
            val bound = IUnzipService.Stub.asInterface(binder)
            service = bound
            pending.complete(bound)
            set(State.Bound, "Connected")
            // Binder round trips: never on the main thread.
            worker.execute { verify(bound) }
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            drop()
            set(State.Idle, "Service stopped")
        }
    }

    private fun verify(bound: IUnzipService) {
        val dir = GameEngine.findGame()?.assetsDir?.path
            ?: "/storage/emulated/0/Android/data/app.bangbang.probe"
        runCatching { bound.uid to bound.probe(dir) }
            .onSuccess { (uid, ok) ->
                val who = if (uid == 0) "root" else "shell"
                Log.i(TAG, "verified uid=$uid probe=$ok dir=$dir")
                if (ok) set(State.Bound, "Connected as $who, write access verified")
                else set(State.Bound, "Connected as $who, but the game folder is not writable")
            }
            .onFailure { Log.w(TAG, "verify failed", it) }
    }

    @Synchronized
    private fun drop() {
        service = null
        if (pending.isCompleted) pending = CompletableDeferred()
    }

    fun init(context: Context) {
        val app = context.applicationContext
        if (!listening) {
            listening = true
            // Sticky: also fires when the binder arrived before we registered.
            Shizuku.addBinderReceivedListenerSticky { refresh(app) }
            Shizuku.addBinderDeadListener {
                drop()
                set(State.Unavailable, "Shizuku stopped")
            }
            Shizuku.addRequestPermissionResultListener { code, _ ->
                if (code == REQUEST_CODE) refresh(app)
            }
        }
        refresh(app)
    }

    /** Re-reads the real state and binds as soon as that is possible. */
    fun refresh(context: Context) {
        if (isBound) {
            if (state != State.Bound) set(State.Bound, "Connected")
            return
        }
        if (!Shizuku.pingBinder()) {
            set(State.Unavailable, "Shizuku is not running")
        } else if (!hasPermission()) {
            set(State.NoPermission, "Permission needed")
        } else {
            bind(context)
        }
    }

    private fun hasPermission() = runCatching {
        !Shizuku.isPreV11() && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
    }.getOrDefault(false)

    fun requestPermission(context: Context) {
        if (!Shizuku.pingBinder() || hasPermission()) {
            refresh(context)
            return
        }
        runCatching { Shizuku.requestPermission(REQUEST_CODE) }
            .onFailure { set(State.Failed, it.message ?: "Could not request permission") }
    }

    private fun args(context: Context) =
        Shizuku.UserServiceArgs(
            ComponentName(context.packageName, UserService::class.java.name)
        )
            // Mandatory: Shizuku names the process "<package>:service".
            .processNameSuffix("service")
            .daemon(false)
            .debuggable(BuildConfig.DEBUG)
            // A changed version makes Shizuku replace a service from an older build.
            .version(BuildConfig.VERSION_CODE)

    fun bind(context: Context) {
        if (isBound) return
        drop()
        runCatching {
            if (Shizuku.getVersion() < 10) error("Shizuku is too old, please update it")
            Shizuku.bindUserService(args(context), connection)
        }.onSuccess {
            if (state != State.Bound) set(State.Idle, "Connecting")
        }.onFailure {
            Log.e(TAG, "bind failed", it)
            set(State.Failed, it.message ?: "Could not start the service")
        }
    }

    /** Returns the bound [IUnzipService], suspending until connected. */
    suspend fun awaitService(): IUnzipService {
        service?.takeIf { it.asBinder().pingBinder() }?.let { return it }
        return withTimeoutOrNull(BIND_TIMEOUT_MS) { pending.await() }
            ?: throw IllegalStateException("Shizuku service did not connect")
    }
}

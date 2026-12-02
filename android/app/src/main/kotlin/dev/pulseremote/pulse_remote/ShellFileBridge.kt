package dev.pulseremote.pulse_remote

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Reads /sdcard/Android/data/com.lovense.wear through a helper app that can run
 * [LovenseFileService] with ADB-shell (or root) rights: iAdb or Shizuku.
 * Both offer the same steps (ping, permission, bind a user service), so
 * subclasses only fill in the helper's own calls.
 *
 * Method channel: status, connect, list, read, openApp, disconnect.
 */
abstract class ShellFileBridge(protected val context: Context, messenger: BinaryMessenger, channel: String) {
    protected val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    @Volatile private var service: ILovenseFileService? = null
    private var connection: ServiceConnection? = null

    /** The helper's own app (what "installed" checks). */
    protected abstract val helperPackages: List<String>

    /** Name used in error messages. */
    protected abstract val helperName: String

    /** Where to get the helper when it isn't installed. */
    protected abstract val installUri: Uri

    protected abstract fun supported(): Boolean
    protected abstract fun pingBinder(): Boolean
    protected abstract fun checkPermission(): Boolean

    /** Shows the helper's permission prompt; calls [done] with true when granted. */
    protected abstract fun requestPermission(done: (Boolean) -> Unit): () -> Unit

    protected abstract fun bind(component: ComponentName, conn: ServiceConnection)
    protected abstract fun unbind(conn: ServiceConnection?)

    /** Extra fields for "status", e.g. which Shizuku is running. */
    protected open fun extraStatus(): Map<String, Any?> = emptyMap()

    init {
        MethodChannel(messenger, channel).setMethodCallHandler { call, result ->
            worker.execute {
                try {
                    val value: Any? = when (call.method) {
                        "status" -> status()
                        "connect" -> connect()
                        "list" -> requireService().list(call.argument<String>("path"))
                        "read" -> read(call.argument<String>("path")!!, call.argument<Int>("count"))
                        "openApp" -> openApp()
                        "disconnect" -> disconnect()
                        else -> {
                            main.post { result.notImplemented() }
                            return@execute
                        }
                    }
                    main.post { result.success(value) }
                } catch (e: Exception) {
                    main.post { result.error(helperName, e.message ?: e.toString(), null) }
                }
            }
        }
    }

    protected fun installedPackage(): String? = helperPackages.firstOrNull {
        try {
            context.packageManager.getPackageInfo(it, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun running(): Boolean = supported() && try {
        pingBinder()
    } catch (_: Throwable) {
        false
    }

    private fun permitted(): Boolean = running() && try {
        checkPermission()
    } catch (_: Throwable) {
        false
    }

    private fun status(): Map<String, Any?> = mapOf(
        "supported" to supported(),
        "installed" to (installedPackage() != null || running()),
        "running" to running(),
        "permitted" to permitted(),
        "connected" to (service?.asBinder()?.pingBinder() == true),
    ) + extraStatus()

    /** Asks for permission if needed, then starts the file service. Returns a status word. */
    private fun connect(): String {
        if (!supported()) return "unsupported"
        if (!running()) return if (installedPackage() == null) "not_installed" else "not_running"
        if (!permitted()) {
            val answered = CountDownLatch(1)
            var granted = false
            val cancel = requestPermission {
                granted = it
                answered.countDown()
            }
            try {
                answered.await(120, TimeUnit.SECONDS)
            } finally {
                cancel()
            }
            if (!granted) return "denied"
        }
        if (service?.asBinder()?.pingBinder() == true) return "connected"

        val bound = CountDownLatch(1)
        val conn = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                service = if (binder != null && binder.pingBinder()) ILovenseFileService.Stub.asInterface(binder) else null
                bound.countDown()
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                service = null
            }
        }
        val component = ComponentName(context.packageName, LovenseFileService::class.java.name)
        main.post {
            try {
                bind(component, conn)
            } catch (_: Throwable) {
                bound.countDown()
            }
        }
        connection = conn
        bound.await(20, TimeUnit.SECONDS)
        return if (service != null) "connected" else "timeout"
    }

    private fun requireService(): ILovenseFileService =
        service?.takeIf { it.asBinder().pingBinder() } ?: throw IllegalStateException("Not connected to $helperName")

    private fun read(path: String, count: Int?): ByteArray {
        val pfd = requireService().open(path) ?: throw IllegalStateException("Can't open $path")
        ParcelFileDescriptor.AutoCloseInputStream(pfd).use { input ->
            if (count == null) return input.readBytes()
            val buf = ByteArray(count)
            var got = 0
            while (got < count) {
                val n = input.read(buf, got, count - got)
                if (n < 0) break
                got += n
            }
            return buf.copyOf(got)
        }
    }

    /** Opens the helper, or where to get it when it isn't installed. */
    private fun openApp(): Boolean {
        val launch = installedPackage()?.let { context.packageManager.getLaunchIntentForPackage(it) }
            ?: Intent(Intent.ACTION_VIEW, installUri)
        return try {
            context.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun disconnect(): Boolean {
        val c = connection
        if (c != null) main.post { runCatching { unbind(c) } }
        service = null
        connection = null
        return true
    }
}

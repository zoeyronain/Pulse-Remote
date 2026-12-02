package dev.pulseremote.pulse_remote

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * "pulse_remote/apps": helps set up the Lovense pattern import. Checks and
 * opens other apps, and installs a downloaded APK through Android's own
 * installer, which always asks the user to confirm.
 */
class MainActivity : FlutterActivity() {
    private val installAction get() = "$packageName.INSTALL_RESULT"
    private var pendingInstall: MethodChannel.Result? = null
    private var receiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        IadbBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        ShizukuBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pulse_remote/apps").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "installedVersion" -> result.success(installedVersion(call.argument<String>("package")!!))
                    "launch" -> {
                        val intent = packageManager.getLaunchIntentForPackage(call.argument<String>("package")!!)
                        if (intent != null) startActivity(intent)
                        result.success(intent != null)
                    }
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                    )
                    "openInstallSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        )
                        result.success(true)
                    }
                    "apkPackage" -> {
                        @Suppress("DEPRECATION")
                        val info = packageManager.getPackageArchiveInfo(call.argument<String>("path")!!, 0)
                        result.success(info?.packageName)
                    }
                    "install" -> install(call.argument<String>("path")!!, result)
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("failed", e.message, null)
            }
        }
    }

    private fun installedVersion(pkg: String): String? = try {
        @Suppress("DEPRECATION")
        packageManager.getPackageInfo(pkg, 0).versionName ?: ""
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    /** Installs [path] with PackageInstaller; replies "installed", "cancelled" or an error. */
    private fun install(path: String, result: MethodChannel.Result) {
        if (pendingInstall != null) {
            result.error("busy", "Another install is in progress", null)
            return
        }
        pendingInstall = result
        listenForResult()
        val installer = packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        val sessionId = installer.createSession(params)
        installer.openSession(sessionId).use { session ->
            val file = File(path)
            session.openWrite("base.apk", 0, file.length()).use { out ->
                file.inputStream().use { it.copyTo(out) }
                session.fsync(out)
            }
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
            val callback = PendingIntent.getBroadcast(
                this, sessionId, Intent(installAction).setPackage(packageName), flags
            )
            session.commit(callback.intentSender)
        }
    }

    private fun listenForResult() {
        if (receiver != null) return
        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, -999)) {
                    PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                        @Suppress("DEPRECATION")
                        val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                        if (confirm != null) startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    PackageInstaller.STATUS_SUCCESS -> finish("installed")
                    PackageInstaller.STATUS_FAILURE_ABORTED -> finish("cancelled")
                    else -> {
                        val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "status $status"
                        pendingInstall?.error("install_failed", msg, null)
                        pendingInstall = null
                    }
                }
            }
        }
        val filter = IntentFilter(installAction)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receiver, filter)
        }
    }

    private fun finish(outcome: String) {
        pendingInstall?.success(outcome)
        pendingInstall = null
    }

    override fun onDestroy() {
        receiver?.let { unregisterReceiver(it) }
        receiver = null
        super.onDestroy()
    }
}

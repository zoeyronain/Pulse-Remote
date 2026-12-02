package dev.pulseremote.pulse_remote

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import rikka.shizuku.Shizuku

/**
 * "pulse_remote/shizuku": Shizuku runs [LovenseFileService] with ADB-shell (or
 * root) rights. Works with Shizuku-Next, the official Shizuku and other forks
 * that keep its package name and API (moe.shizuku.privileged.api).
 */
class ShizukuBridge(context: Context, messenger: BinaryMessenger) :
    ShellFileBridge(context, messenger, "pulse_remote/shizuku") {
    private var args: Shizuku.UserServiceArgs? = null

    override val helperPackages = listOf(SHIZUKU_PACKAGE)
    override val helperName = "Shizuku"
    override val installUri: Uri = Uri.parse("https://github.com/rushiranpise/Shizuku-Next/releases/latest")

    // Shizuku runs from Android 7 (USB/root start); wireless start needs Android 11.
    override fun supported() = true

    // Shizuku older than v11 has a different API.
    override fun pingBinder() = Shizuku.pingBinder() && !Shizuku.isPreV11()
    override fun checkPermission() = Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED

    override fun requestPermission(done: (Boolean) -> Unit): () -> Unit {
        val listener = Shizuku.OnRequestPermissionResultListener { code, result ->
            if (code == PERMISSION_CODE) done(result == PackageManager.PERMISSION_GRANTED)
        }
        Shizuku.addRequestPermissionResultListener(listener, main)
        // "Deny and don't ask again": Shizuku won't show the prompt.
        if (Shizuku.shouldShowRequestPermissionRationale()) {
            done(false)
        } else {
            Shizuku.requestPermission(PERMISSION_CODE)
        }
        return { Shizuku.removeRequestPermissionResultListener(listener) }
    }

    override fun bind(component: ComponentName, conn: ServiceConnection) {
        val a = Shizuku.UserServiceArgs(component)
            .daemon(false)
            .processNameSuffix("lovense_files")
            .debuggable(false)
            .version(BuildConfig.VERSION_CODE)
        args = a
        Shizuku.bindUserService(a, conn)
    }

    override fun unbind(conn: ServiceConnection?) {
        args?.let { Shizuku.unbindUserService(it, conn, true) }
        args = null
    }

    /** Which rights Shizuku runs with: "root", "adb" or null. */
    override fun extraStatus(): Map<String, Any?> = mapOf(
        "mode" to try {
            when (Shizuku.getUid()) {
                0 -> "root"
                2000 -> "adb"
                else -> null
            }
        } catch (_: Throwable) {
            null
        },
    )

    companion object {
        const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
        private const val PERMISSION_CODE = 4703
    }
}

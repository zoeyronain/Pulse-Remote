package dev.pulseremote.pulse_remote

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import com.iadb.Iadb
import io.flutter.plugin.common.BinaryMessenger

/**
 * "pulse_remote/iadb": the iAdb app (com.iadb.helper) runs [LovenseFileService]
 * with ADB-shell rights over the phone's own wireless debugging. No PC or root.
 */
class IadbBridge(context: Context, messenger: BinaryMessenger) :
    ShellFileBridge(context, messenger, "pulse_remote/iadb") {
    private var args: Iadb.UserServiceArgs? = null

    override val helperPackages = listOf(IADB_PACKAGE)
    override val helperName = "iAdb"
    override val installUri: Uri = Uri.parse("https://play.google.com/store/apps/details?id=$IADB_PACKAGE")

    override fun supported() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
    override fun pingBinder() = Iadb.pingBinder()
    override fun checkPermission() = Iadb.checkSelfPermission() == PackageManager.PERMISSION_GRANTED

    override fun requestPermission(done: (Boolean) -> Unit): () -> Unit {
        val listener = Iadb.OnRequestPermissionResultListener { code, result ->
            if (code == PERMISSION_CODE) done(result == PackageManager.PERMISSION_GRANTED)
        }
        Iadb.addRequestPermissionResultListener(listener, main)
        Iadb.requestPermission(PERMISSION_CODE)
        return { Iadb.removeRequestPermissionResultListener(listener) }
    }

    override fun bind(component: ComponentName, conn: ServiceConnection) {
        val a = Iadb.UserServiceArgs(component)
            .daemon(false)
            .processNameSuffix("lovense_files")
            .debuggable(false)
            .version(BuildConfig.VERSION_CODE)
        args = a
        Iadb.bindUserService(a, conn)
    }

    override fun unbind(conn: ServiceConnection?) {
        args?.let { Iadb.unbindUserService(it, conn, true) }
        args = null
    }

    companion object {
        const val IADB_PACKAGE = "com.iadb.helper"
        private const val PERMISSION_CODE = 4702
    }
}

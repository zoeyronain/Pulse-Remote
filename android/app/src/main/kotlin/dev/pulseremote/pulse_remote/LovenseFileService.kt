package dev.pulseremote.pulse_remote

import android.content.Context
import android.os.ParcelFileDescriptor
import androidx.annotation.Keep
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.system.exitProcess

/**
 * Started by iAdb or Shizuku in a separate process with ADB-shell (or root)
 * rights, which can read other apps' Android/data folders. Read-only, and
 * limited to Lovense Remote's Android/data folder and its private
 * `databases` folder (which only opens when Shizuku runs with root).
 */
class LovenseFileService() : ILovenseFileService.Stub() {
    @Keep
    constructor(@Suppress("UNUSED_PARAMETER") context: Context) : this()

    private val roots: List<String> = listOf(ROOT, PRIVATE_DATABASES, PRIVATE_DATABASES_USER0)
        .mapNotNull { runCatching { File(it).canonicalPath }.getOrNull() }
        .distinct()

    /** The file at [path] if it is inside one of [roots], else null. */
    private fun allowed(path: String?): File? {
        if (path == null) return null
        val f = File(path)
        val canonical = try {
            f.canonicalPath
        } catch (_: Exception) {
            return null
        }
        return if (roots.any { canonical == it || canonical.startsWith("$it/") }) f else null
    }

    override fun destroy() {
        exitProcess(0)
    }

    override fun destroyShizuku() = destroy()

    override fun exit() = destroy()

    override fun list(path: String?): String? {
        val dir = allowed(path) ?: return null
        val files = dir.listFiles() ?: return null
        val out = JSONArray()
        for (f in files) {
            out.put(
                JSONObject()
                    .put("n", f.name)
                    .put("d", f.isDirectory)
                    .put("l", if (f.isFile) f.length() else 0L)
                    .put("m", f.lastModified())
            )
        }
        return out.toString()
    }

    override fun open(path: String?): ParcelFileDescriptor? {
        val f = allowed(path) ?: return null
        return try {
            ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        const val ROOT = "/storage/emulated/0/Android/data/com.lovense.wear"

        // Names, authors and playlists (wear.db). Needs root to open.
        const val PRIVATE_DATABASES = "/data/data/com.lovense.wear/databases"
        const val PRIVATE_DATABASES_USER0 = "/data/user/0/com.lovense.wear/databases"
    }
}

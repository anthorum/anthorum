package org.anthorum.app

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/// Family AI (decision 0059, AIP.7b): a shared space can send the phone's new
/// screenshots to the owner's AI by itself. This bridge only reads: it lists
/// images in a Screenshots folder added after a time, and says whether the
/// phone is on Wi-Fi. Channel `org.anthorum.app/screenshots`.
class ScreenshotsBridge(
    private val context: Context,
    messenger: BinaryMessenger,
    private val activity: Activity,
) {
    companion object {
        const val REQUEST_CODE = 4711
        const val MAX_BYTES = 20 * 1024 * 1024

        /// One answer holds at most this much, so it fits a small phone's
        /// memory; the next call goes on from there.
        const val MAX_REPLY_BYTES = 24L * 1024 * 1024
    }

    private val channel = MethodChannel(messenger, "org.anthorum.app/screenshots")
    private val worker = Executors.newSingleThreadExecutor()
    private var pendingAccess: MethodChannel.Result? = null

    private val permission =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES
        else Manifest.permission.READ_EXTERNAL_STORAGE

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasAccess" -> result.success(hasAccess())
                "requestAccess" -> requestAccess(result)
                "onWifi" -> result.success(onWifi())
                "newScreenshots" -> {
                    val since = (call.argument<Number>("since") ?: 0).toLong()
                    val after = (call.argument<Number>("after") ?: 0).toLong()
                    val limit = (call.argument<Number>("limit") ?: 20).toInt()
                    worker.execute {
                        val found = try {
                            newScreenshots(since, after, limit)
                        } catch (e: Throwable) {
                            // Also OutOfMemoryError: Dart must get an answer.
                            activity.runOnUiThread { result.error("read", e.message, null) }
                            return@execute
                        }
                        activity.runOnUiThread { result.success(found) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hasAccess() =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun requestAccess(result: MethodChannel.Result) {
        if (hasAccess()) {
            result.success(true)
            return
        }
        pendingAccess?.success(false)
        pendingAccess = result
        activity.requestPermissions(arrayOf(permission), REQUEST_CODE)
    }

    /// From MainActivity.onRequestPermissionsResult; true when handled.
    fun onPermissionResult(requestCode: Int, grants: IntArray): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val granted = grants.isNotEmpty() && grants[0] == PackageManager.PERMISSION_GRANTED
        pendingAccess?.success(granted)
        pendingAccess = null
        return true
    }

    private fun onWifi(): Boolean {
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = manager.getNetworkCapabilities(manager.activeNetwork) ?: return false
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    /// Images in a folder named Screenshots added after [since] (ms), oldest
    /// first: id, name, added (ms) and bytes; files over 20 MB are skipped. The
    /// list ends at [limit], or early when it holds [MAX_REPLY_BYTES], also in
    /// the middle of a second: [after] is the id of the last picture the caller
    /// got from the second [since], 0 when it has that whole second.
    internal fun newScreenshots(since: Long, after: Long, limit: Int): List<Map<String, Any>> {
        if (!hasAccess()) return emptyList()
        val columns = mutableListOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATE_ADDED,
            MediaStore.Images.Media.SIZE,
        )
        val folder = if (Build.VERSION.SDK_INT >= 29) {
            columns.add(MediaStore.Images.Media.RELATIVE_PATH)
            "${MediaStore.Images.Media.RELATIVE_PATH} LIKE ?"
        } else {
            @Suppress("DEPRECATION")
            columns.add(MediaStore.Images.Media.DATA)
            @Suppress("DEPRECATION")
            "${MediaStore.Images.Media.DATA} LIKE ?"
        }
        val added = MediaStore.Images.Media.DATE_ADDED
        val second = (since / 1000).toString()
        val later = if (after > 0)
            "($added > ? OR ($added = ? AND ${MediaStore.Images.Media._ID} > ?))"
        else "$added > ?"
        val selection = "$folder AND $later"
        val args = if (after > 0) arrayOf("%Screenshots%", second, second, after.toString())
        else arrayOf("%Screenshots%", second)
        val found = mutableListOf<Map<String, Any>>()
        var total = 0L
        context.contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            columns.toTypedArray(),
            selection,
            args,
            "$added ASC, ${MediaStore.Images.Media._ID} ASC",
        )?.use { cursor ->
            val id = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val name = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
            val at = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_ADDED)
            val size = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
            while (cursor.moveToNext()) {
                if (found.size >= limit) break
                if (cursor.getLong(size) > MAX_BYTES) continue
                val uri = ContentUris.withAppendedId(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cursor.getLong(id))
                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    ?: continue
                if (found.isNotEmpty() && total + bytes.size > MAX_REPLY_BYTES) break
                total += bytes.size
                found.add(mapOf(
                    "id" to cursor.getLong(id),
                    "name" to (cursor.getString(name) ?: "screenshot.png"),
                    "added" to cursor.getLong(at) * 1000,
                    "bytes" to bytes,
                ))
            }
        }
        return found
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
        pendingAccess?.success(false)
        pendingAccess = null
    }
}

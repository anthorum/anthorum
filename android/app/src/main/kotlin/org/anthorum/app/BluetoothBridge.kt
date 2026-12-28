package org.anthorum.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Sync over Bluetooth between paired phones ([BluetoothSync]): permissions,
/// the switch of Android's Bluetooth, start and stop. Channel
/// `org.anthorum.app/bluetooth`; it calls `linked` and `changed` back.
internal class BluetoothBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "org.anthorum.app/bluetooth")
    private val adapter: BluetoothAdapter? =
        (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    private val saved = activity.getSharedPreferences(BluetoothSync.SAVED, Context.MODE_PRIVATE)
    private var sync: BluetoothSync? = null
    private var asking: MethodChannel.Result? = null
    private var faster: Pair<String, MethodChannel.Result>? = null

    /// Channels without pairing the phones in Android first came with Android 10.
    /// Android 10 and 11 want location for it, which the Google Play build does
    /// not ask for (docs/google-play.md): there it starts with Android 12.
    private val supported by lazy {
        Build.VERSION.SDK_INT >= 29 && adapter != null &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) &&
            (Build.VERSION.SDK_INT >= 31 || Manifest.permission.ACCESS_FINE_LOCATION in
                activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
                    .requestedPermissions.orEmpty())
    }

    private val permissions =
        if (Build.VERSION.SDK_INT >= 31) arrayOf(
            Manifest.permission.BLUETOOTH_SCAN,
            Manifest.permission.BLUETOOTH_CONNECT,
            Manifest.permission.BLUETOOTH_ADVERTISE,
        )
        // Up to Android 11 a search for Bluetooth devices counts as location.
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> result.success(state())
                // The person's switch, kept on this phone.
                "choose" -> {
                    saved.edit().putBoolean(CHOSEN, call.arguments as Boolean).apply()
                    result.success(state())
                }
                "ask" -> ask(result)
                "run" -> {
                    run(call.argument<String>("self")!!, call.argument<List<String>>("peers")!!)
                    result.success(state())
                }
                "stop" -> {
                    stop()
                    result.success(state())
                }
                "faster" -> askFaster(call.arguments as String, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun granted() = permissions.all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun locationOff(): Boolean {
        if (Build.VERSION.SDK_INT !in 29..30) return false
        val location = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return !location.isLocationEnabled
    }

    private fun state(): Map<String, Any?> {
        if (!supported) return mapOf("supported" to false)
        return mapOf(
            "supported" to true,
            "chosen" to saved.getBoolean(CHOSEN, false),
            "granted" to granted(),
            "on" to (adapter?.isEnabled == true),
            "locationOff" to locationOff(),
            "speeds" to BluetoothSync.speeds(activity),
        ) + (if (Build.VERSION.SDK_INT >= 29) sync?.state().orEmpty() else emptyMap())
    }

    /// Asks for the permission, then to switch Bluetooth on; answers [state].
    private fun ask(result: MethodChannel.Result) {
        if (!supported) return result.success(state())
        asking?.success(state())
        asking = result
        if (granted()) switchOn() else activity.requestPermissions(permissions, PERMISSION_CODE)
    }

    @SuppressLint("MissingPermission")
    private fun switchOn() {
        if (granted() && adapter?.isEnabled == false) {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), ENABLE_CODE)
        } else {
            answer()
        }
    }

    private fun answer() {
        asking?.success(state())
        asking = null
    }

    /// The faster kind needs one of the two phones to be seen by the other
    /// once, which only the person can allow.
    private fun askFaster(peer: String, result: MethodChannel.Result) {
        if (sync == null || !granted()) return result.success(false)
        faster?.second?.success(false)
        faster = peer to result
        @Suppress("DEPRECATION")
        activity.startActivityForResult(
            Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
                .putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120),
            VISIBLE_CODE,
        )
    }

    /// From MainActivity.onRequestPermissionsResult; true when handled.
    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != PERMISSION_CODE) return false
        switchOn()
        return true
    }

    /// From MainActivity.onActivityResult; true when handled.
    @SuppressLint("MissingPermission")
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode == ENABLE_CODE) {
            answer()
            return true
        }
        if (requestCode != VISIBLE_CODE) return false
        val (peer, result) = faster ?: return true
        faster = null
        val name = if (granted()) adapter?.name else null
        val visible = resultCode != Activity.RESULT_CANCELED && name != null
        if (visible && Build.VERSION.SDK_INT >= 29) sync?.visibleAs(name!!, peer)
        result.success(visible)
        return true
    }

    private fun run(self: String, peers: List<String>) {
        if (!supported || !granted() || Build.VERSION.SDK_INT < 29) return
        val running = sync ?: BluetoothSync(
            activity, adapter!!, BluetoothNode, { MainActivity.foreground },
            object : BluetoothSync.Events {
                override fun linked(peer: String) = tell("linked", peer)
                override fun changed() = tell("changed", null)
            },
        ).also { sync = it }
        running.run(self, peers)
    }

    private fun tell(what: String, value: Any?) =
        activity.runOnUiThread { channel.invokeMethod(what, value) }

    private fun stop() {
        if (Build.VERSION.SDK_INT >= 29) sync?.stop()
        sync = null
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        stop()
        asking = null
        faster = null
    }

    private companion object {
        const val CHOSEN = "on"
        const val PERMISSION_CODE = 4712
        const val ENABLE_CODE = 4713
        const val VISIBLE_CODE = 4714
    }
}

package org.anthorum.app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// The kind of connection, for when sync may run (lib/sync_when.dart). Channel
/// `org.anthorum.app/network`: `now` answers `wifi`, `mobile`, `roaming` or
/// `none`, and `changed` is called with the same when it becomes another one.
/// A Wi-Fi that Android counts as metered, such as a phone's hotspot, is
/// `mobile`.
class NetworkBridge(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.anthorum.app/network")
    private val networks =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private var said: String? = null
    private var disposed = false

    private val watch = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = tell(kind(caps))
        override fun onLost(network: Network) = tell("none")
    }

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "now") {
                said = kind(networks.getNetworkCapabilities(networks.activeNetwork))
                result.success(said)
            } else {
                result.notImplemented()
            }
        }
        try {
            networks.registerDefaultNetworkCallback(watch)
        } catch (e: RuntimeException) {
            Log.w("Anthorum", "No word of the kind of network", e)
        }
    }

    private fun tell(kind: String) {
        main.post {
            if (disposed || kind == said) return@post
            said = kind
            Log.i("Anthorum", "Network: $kind")
            channel.invokeMethod("changed", kind)
        }
    }

    private fun kind(caps: NetworkCapabilities?): String = when {
        caps == null -> "none"
        roams(caps) -> "roaming"
        // A SIM with unlimited data is not metered, and still not Wi-Fi.
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) -> "mobile"
        else -> "wifi"
    }

    private fun roams(caps: NetworkCapabilities): Boolean =
        if (Build.VERSION.SDK_INT >= 28) {
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)
        } else {
            @Suppress("DEPRECATION")
            networks.activeNetworkInfo?.isRoaming == true
        }

    fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        try {
            networks.unregisterNetworkCallback(watch)
        } catch (e: IllegalArgumentException) {
            // It was never registered.
        }
    }
}

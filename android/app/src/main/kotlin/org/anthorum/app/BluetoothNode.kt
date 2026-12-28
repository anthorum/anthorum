package org.anthorum.app

/// The device tunnel of the native library, which `MainActivity.p2pReady`
/// loads. Until then every call says that nothing runs.
internal object BluetoothNode : TunnelNode {
    private external fun bridge(peer: String, port: Int): Int
    private external fun route(peer: String): String

    override fun join(peer: String, port: Int): Int =
        try { bridge(peer, port) } catch (e: UnsatisfiedLinkError) { 0 }

    override fun routeOf(peer: String): String =
        try { route(peer) } catch (e: UnsatisfiedLinkError) { "offline" }
}

internal interface TunnelNode {
    /// Joins [peer] over the link behind [port] on 127.0.0.1; 0 ends that.
    /// The tunnel's own UDP port, or 0 when it does not run or [peer] is not
    /// paired.
    fun join(peer: String, port: Int): Int

    /// How [peer] is connected now: bluetooth, lan, direct, relay or offline.
    fun routeOf(peer: String): String
}

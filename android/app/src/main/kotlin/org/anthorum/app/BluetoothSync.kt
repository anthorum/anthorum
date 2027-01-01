package org.anthorum.app

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit

/// Keeps a Bluetooth link to each paired phone that no network reaches, and
/// lets go of it when a network does. The link carries the device tunnel's own
/// encrypted packets, so what goes over it and who may read it is as on any
/// other connection.
///
/// Of two phones the one with the smaller id looks and connects, as it also
/// runs the sync; the other one calls out.
@RequiresApi(Build.VERSION_CODES.Q)
internal class BluetoothSync(
    context: Context,
    private val adapter: BluetoothAdapter,
    private val node: TunnelNode,
    /// Whether the app is on screen: only then this phone looks and calls out.
    private val inFront: () -> Boolean,
    private val events: Events,
) : BluetoothRadio.Events, BluetoothPeer.Events {
    interface Events {
        /// A link to [peer] is there: sync now.
        fun linked(peer: String)

        /// Something [state] tells is different.
        fun changed()
    }

    private inner class Known(val peer: BluetoothPeer) {
        val id get() = peer.id
        var offlineSince: Long? = nowMillis()
        var networkSince: Long? = null
        var onlineThere = false
        var restUntil = 0L
        var noRestUntil = 0L
        var dialAgain = 0L
        var failures = 0
        var classicAgain = 0L
        var classicFailures = 0
    }

    private val app = context.applicationContext
    private val radio = BluetoothRadio(app, adapter, this)
    private val saved = app.getSharedPreferences(SAVED, Context.MODE_PRIVATE)

    /// Everything below is touched on this one thread only.
    private val loop = Executors.newSingleThreadScheduledExecutor { Thread(it, "bluetooth-sync") }
    private val dialer = Executors.newSingleThreadExecutor { Thread(it, "bluetooth-dial") }
    private val known = HashMap<String, Known>()
    private var self = ""
    private var dialing = false
    private var onlineSince: Long? = null
    private var ended = false
    @Volatile private var fault: String? = null
    @Volatile private var links: Map<String, BluetoothPeer> = emptyMap()

    init {
        loop.scheduleWithFixedDelay({ guarded { tick() } }, 0, 3, TimeUnit.SECONDS)
    }

    private fun guarded(work: () -> Unit) {
        try {
            if (!ended) work()
        } catch (e: Exception) {
            // SecurityException: the permission was taken back meanwhile.
            Log.w(TAG, "Bluetooth sync", e)
            tell(e.message ?: e.javaClass.simpleName)
        }
    }

    private fun post(work: () -> Unit) {
        try {
            loop.execute { guarded(work) }
        } catch (_: RejectedExecutionException) {
            // Stopped meanwhile.
        }
    }

    /// Links this device, [self], with [peers], the paired devices; those no
    /// longer named are let go.
    fun run(self: String, peers: List<String>) = post {
        this.self = self
        val gone = (known.keys - peers.toSet()).mapNotNull { known.remove(it) }
        for (id in peers) if (id != self) known.getOrPut(id) { Known(BluetoothPeer(id, node, this)) }
        links = known.mapValues { it.value.peer }
        for (one in gone) one.peer.close()
        tick()
    }

    /// Called from the main thread; the object is not used again.
    fun stop() {
        post {
            ended = true
            radio.stop()
            links = emptyMap()
            for (one in known.values) one.peer.close()
            known.clear()
        }
        loop.shutdown()
        dialer.shutdown()
    }

    /// Per linked device: which kind and how fast.
    fun state(): Map<String, Any?> = mapOf(
        "links" to links.values.mapNotNull { peer ->
            peer.link?.let { mapOf("peer" to peer.id, "kind" to it.kind, "speed" to it.speed) }
        },
        "fault" to fault,
    )

    /// This phone can be seen under [name] for two minutes: [peer] looks for it
    /// with classic Bluetooth, once, and remembers where it is.
    fun visibleAs(name: String, peer: String) = post {
        known[peer]?.peer?.link?.tell(Frame.NAME, name.toByteArray())
    }

    private fun tick() {
        if (!adapter.isEnabled) {
            fault = null
            radio.stop()
            for (one in known.values) one.peer.close()
            return
        }
        val now = nowMillis()
        val online = hasInternet()
        if (!online) onlineSince = null else if (onlineSince == null) onlineSince = now
        for (one in known.values) {
            one.peer.tick()
            follow(one, now)
        }
        val front = inFront()
        radio.listen(withLowEnergy = known.keys.any { it < self })
        // Every phone that may call is told apart by the tag, so one call does for all.
        val call = front && known.values.any { it.id < self && it.peer.link == null }
        radio.callOut(if (call) BluetoothTag.of(self, BluetoothTag.slot(System.currentTimeMillis())) else null)
        if (!dialing) radio.look(front && known.values.any { wanted(it, now) })
    }

    /// Lets go of a link that a network has made needless.
    private fun follow(one: Known, now: Long) {
        val route = node.routeOf(one.id)
        val network = route != "offline" && route != "bluetooth"
        if (!network) one.networkSince = null else if (one.networkSince == null) one.networkSince = now
        val link = one.peer.link
        // For a while after a break the tunnel still says "bluetooth".
        if (network || link != null && route == "bluetooth") one.offlineSince = null
        else if (one.offlineSince == null) one.offlineSince = now
        if (link == null) return
        link.tell(Frame.ONLINE, byteArrayOf(if (onlineSince != null) 1 else 0))
        if (self > one.id) return
        if (one.networkSince?.let { now - it > 60_000 } == true) {
            one.peer.close()
        } else if (one.onlineThere && onlineSince?.let { now - it > 60_000 } == true &&
            now - link.since > 60_000 && now > one.noRestUntil) {
            // Both have internet, yet the tunnel stays with the link it has. A
            // short rest makes it try the network, where large files go too.
            one.restUntil = now + 60_000
            one.noRestUntil = now + 10 * 60_000
            one.peer.close()
        } else if (link.kind == BluetoothLink.LOW_ENERGY && now - link.since > 3_000 && !dialing &&
            now > one.classicAgain && one.classicFailures < 3) {
            address(one.id)?.let { dialClassic(one, it) }
        }
    }

    /// Whether this phone is to connect to it now.
    private fun wanted(one: Known, now: Long): Boolean {
        if (self > one.id || one.peer.link != null || now < one.restUntil || now < one.dialAgain) return false
        // A sync every 20 seconds tries the network first, where there is one.
        val patience = if (onlineSince == null) 3_000 else 25_000
        return one.offlineSince?.let { now - it >= patience } == true
    }

    private fun hasInternet(): Boolean {
        val manager = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        return manager.getNetworkCapabilities(manager.activeNetwork)
            ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
    }

    override fun seen(device: BluetoothDevice, channel: Int, tag: ByteArray) = post {
        if (dialing) return@post
        val now = nowMillis()
        val slot = BluetoothTag.slot(System.currentTimeMillis())
        val id = BluetoothTag.owner(tag, known.values.filter { wanted(it, now) }.map { it.id }, slot)
        val one = known[id] ?: return@post
        // Connecting while it looks fails more often than not.
        radio.look(false)
        dial(one, { radio.dialLowEnergy(device, channel) }) {
            one.failures++
            one.dialAgain = nowMillis() + minOf(60_000L, 5_000L * one.failures)
        }
    }

    /// Gives [peer] its [link]. False when the tunnel refuses it, or when the
    /// device was let go while the two were still connecting.
    private fun join(peer: BluetoothPeer, link: BluetoothLink): Boolean {
        if (!peer.attach(link)) return false
        if (links[peer.id] === peer) return true
        peer.close()
        return false
    }

    private fun dialClassic(one: Known, address: String) =
        dial(one, { radio.dialClassic(address) }) {
            one.classicFailures++
            one.classicAgain = nowMillis() + 30_000
        }

    private fun dial(one: Known, connect: () -> BluetoothLink, failed: () -> Unit) {
        dialing = true
        val me = BluetoothTag.of(self, BluetoothTag.slot(System.currentTimeMillis()))
        dialer.execute {
            var link: BluetoothLink? = null
            try {
                link = connect()
                val there = radio.within(link) {
                    link.hello(me)
                    link.readHello()
                }
                val slot = BluetoothTag.slot(System.currentTimeMillis())
                if (BluetoothTag.owner(there, listOf(one.id), slot) == null ||
                    !join(one.peer, link)) throw java.io.IOException("Not the paired device")
                post {
                    dialing = false
                    one.failures = 0
                }
            } catch (e: Exception) {
                Log.i(TAG, "Could not connect: ${e.message}")
                link?.close()
                post {
                    dialing = false
                    failed()
                }
            }
        }
    }

    /// Whoever connected says who it is within seconds, or is turned away.
    override fun arrived(socket: BluetoothSocket, kind: String) {
        kotlin.concurrent.thread(name = "bluetooth-hello", isDaemon = true) {
            var link: BluetoothLink? = null
            try {
                link = radio.link(socket, kind)
                val tag = radio.within(link) { link.readHello() }
                val now = System.currentTimeMillis()
                val id = BluetoothTag.owner(tag, links.keys, BluetoothTag.slot(now))
                val peer = links[id] ?: throw java.io.IOException("Not a paired device")
                radio.within(link) { link.hello(BluetoothTag.of(self, BluetoothTag.slot(now))) }
                if (!join(peer, link)) throw java.io.IOException("The device tunnel does not run")
                if (kind == BluetoothLink.CLASSIC) remember(peer.id, socket.remoteDevice.address)
            } catch (e: Exception) {
                Log.i(TAG, "Turned away: ${e.message}")
                link?.close() ?: runCatching { socket.close() }
            }
        }
    }

    override fun failed(what: String) {
        Log.w(TAG, what)
        tell(what)
    }

    /// Keeps [what] went wrong until a link opens or Bluetooth is off; a fault
    /// that is there already is not told again.
    private fun tell(what: String) {
        if (fault == what) return
        fault = what
        events.changed()
    }

    override fun linked(peer: BluetoothPeer) {
        Log.i(TAG, "linked ${peer.link?.kind}")
        fault = null
        events.linked(peer.id)
        events.changed()
        post {
            known[peer.id]?.let {
                // At once also after a change to the faster link.
                it.onlineThere = false
                // Close to each other again: the faster kind gets new tries.
                it.classicFailures = 0
            }
        }
    }

    override fun ended(peer: BluetoothPeer) {
        Log.i(TAG, "link ended")
        events.changed()
        // No need to try the network first: it was not there just now either.
        post { known[peer.id]?.let { if (it.networkSince == null) it.offlineSince = nowMillis() - 60_000 } }
    }

    override fun measured(peer: BluetoothPeer, link: BluetoothLink) {
        saved.edit().putString("speed ${peer.id}", "${link.kind} ${link.speed} ${System.currentTimeMillis()}").apply()
        events.changed()
    }

    override fun control(peer: BluetoothPeer, frame: Frame) = when (frame.type) {
        Frame.ONLINE -> post { known[peer.id]?.onlineThere = frame.body.firstOrNull() == 1.toByte() }
        Frame.NAME -> post {
            val one = known[peer.id] ?: return@post
            radio.searchClassic(String(frame.body)) { address ->
                post {
                    if (one.peer.link?.kind == BluetoothLink.LOW_ENERGY && !dialing) {
                        dial(one, {
                            radio.dialClassic(address).also { remember(one.id, address) }
                        }) { forget(one.id, address) }
                    }
                }
            }
        }
        else -> Unit
    }

    private fun address(id: String): String? = saved.getString("classic $id", null)

    private fun remember(id: String, address: String) =
        saved.edit().putString("classic $id", address).apply()

    /// Another phone with the same name.
    private fun forget(id: String, address: String) {
        if (address(id) == address) saved.edit().remove("classic $id").apply()
    }

    companion object {
        const val TAG = "AnthorumBluetooth"
        const val SAVED = "bluetooth_sync"

        /// The last speed measured with each device, also of earlier runs.
        fun speeds(context: Context): Map<String, Map<String, Any>> =
            context.getSharedPreferences(SAVED, Context.MODE_PRIVATE).all.mapNotNull { (key, value) ->
                val parts = (value as? String)?.split(' ')
                if (!key.startsWith("speed ") || parts?.size != 3) null
                else key.removePrefix("speed ") to mapOf(
                    "kind" to parts[0],
                    "speed" to (parts[1].toIntOrNull() ?: 0),
                    "at" to (parts[2].toLongOrNull() ?: 0L),
                )
            }.toMap()
    }
}

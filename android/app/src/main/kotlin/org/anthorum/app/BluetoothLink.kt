package org.anthorum.app

import java.io.BufferedInputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

internal fun nowMillis(): Long = System.nanoTime() / 1_000_000

/// One piece on the radio: a type, a length and the body.
internal class Frame(val type: Char, val body: ByteArray) {
    companion object {
        /// The first piece each way: who this is ([BluetoothTag]).
        const val HELLO = 'H'
        /// A datagram of the device tunnel, encrypted by it.
        const val DATA = 'D'
        /// So many bytes of [DATA] arrived.
        const val ACK = 'A'
        /// "I can be seen under this name now": look for me with classic
        /// Bluetooth.
        const val NAME = 'N'
        /// Whether this phone has internet: 1 or 0.
        const val ONLINE = 'I'
        private const val TYPES = "HDANI"

        fun bytes(type: Char, body: ByteArray): ByteArray = ByteBuffer.allocate(3 + body.size)
            .put(type.code.toByte()).putShort(body.size.toShort()).put(body).array()

        fun read(input: DataInputStream): Frame {
            val type = input.readByte().toInt().toChar()
            // Android ends a closed Low Energy channel with a few stray bytes.
            if (type !in TYPES) throw IOException("Not a Bluetooth sync link")
            return Frame(type, ByteArray(input.readUnsignedShort()).also(input::readFully))
        }
    }
}

/// How fast bytes go over a link while they go: pauses between two notes do not
/// count.
internal class SpeedMeter(private val clock: () -> Long = ::nowMillis) {
    private var start = 0L
    private var last = -PAUSE - 1
    private var bytes = 0L

    /// Bytes per second; 0 until enough went over.
    @Volatile var speed = 0
        private set

    /// True when [speed] changed.
    @Synchronized fun add(count: Int): Boolean {
        val now = clock()
        if (now - last > PAUSE) {
            // This piece was under way before the clock started.
            start = now
            bytes = 0
            last = now
            return false
        }
        last = now
        bytes += count
        val took = now - start
        if (bytes < SAMPLE || took < 50) return false
        val sample = (bytes * 1000 / took).toInt()
        speed = if (speed == 0) sample else (speed * 3 + sample) / 4
        start = now
        bytes = 0
        return true
    }

    private companion object {
        const val PAUSE = 500L
        const val SAMPLE = 16 * 1024
    }
}

/// A Bluetooth connection of one [kind] after both sides said who they are.
/// Android takes about a megabyte into its own buffers at once, so the sender
/// waits for the other side to say what arrived: at most [window] bytes are
/// under way.
internal class BluetoothLink(
    val kind: String,
    input: InputStream,
    private val output: OutputStream,
    private val window: Int,
    private val release: () -> Unit,
) : Closeable {
    interface Owner {
        fun data(body: ByteArray)
        fun control(link: BluetoothLink, frame: Frame)
        fun measured(link: BluetoothLink)
        fun ended(link: BluetoothLink)
    }

    private val input = DataInputStream(BufferedInputStream(input, 16 * 1024))
    private val closed = AtomicBoolean()
    private val monitor = Object()
    private val waiting = ArrayDeque<ByteArray>()
    private val control = ArrayDeque<ByteArray>()
    private var underWay = 0
    private var moved = nowMillis()
    private var owed = 0
    private var owedSince = 0L
    private val sent = SpeedMeter()
    private val received = SpeedMeter()

    val isOpen get() = !closed.get()
    val since = nowMillis()

    /// The better of both directions: the other one carries only answers.
    val speed get() = maxOf(sent.speed, received.speed)

    /// Says who this is and reads who the other side is.
    fun hello(tag: ByteArray) = write(Frame.HELLO, byteArrayOf(VERSION) + tag)

    fun readHello(): ByteArray {
        val frame = Frame.read(input)
        if (frame.type != Frame.HELLO || frame.body.size < 1 + BluetoothTag.SIZE ||
            frame.body[0] != VERSION) throw IOException("Another version of Bluetooth sync")
        return frame.body.copyOfRange(1, 1 + BluetoothTag.SIZE)
    }

    fun start(owner: Owner) {
        thread(name = "bluetooth-in", isDaemon = true) {
            try {
                while (isOpen) take(Frame.read(input), owner)
            } catch (_: IOException) {
                // The link broke; the next one goes on.
            } finally {
                close()
                owner.ended(this)
            }
        }
        thread(name = "bluetooth-out", isDaemon = true) {
            try {
                while (true) output.write(next() ?: break)
            } catch (_: IOException) {
                // The reader above says that it ended.
            } finally {
                close()
            }
        }
    }

    /// A datagram to send. One too many is dropped, as on any network: the
    /// tunnel sends it again, slower.
    fun offer(datagram: ByteArray) = synchronized(monitor) {
        if (waiting.size < MAX_WAITING) {
            waiting.addLast(datagram)
            monitor.notifyAll()
        }
    }

    fun tell(type: Char, body: ByteArray) = synchronized(monitor) {
        control.addLast(Frame.bytes(type, body))
        monitor.notifyAll()
    }

    /// Nothing arrived there for a long time though something is under way.
    fun stalled(): Boolean = synchronized(monitor) {
        underWay > 0 && nowMillis() - moved > STALL
    }

    private fun take(frame: Frame, owner: Owner) {
        when (frame.type) {
            Frame.DATA -> {
                synchronized(monitor) {
                    if (owed == 0) owedSince = nowMillis()
                    owed += frame.body.size
                    if (owed >= ACK_EVERY) monitor.notifyAll()
                }
                owner.data(frame.body)
                if (received.add(frame.body.size)) owner.measured(this)
            }
            Frame.ACK -> {
                if (frame.body.size < 4) throw IOException("Broken answer")
                val count = ByteBuffer.wrap(frame.body).int
                synchronized(monitor) {
                    underWay = maxOf(0, underWay - maxOf(0, count))
                    moved = nowMillis()
                    monitor.notifyAll()
                }
                if (count > 0 && sent.add(count)) owner.measured(this)
            }
            else -> owner.control(this, frame)
        }
    }

    /// What goes out next, or null when the link is closed.
    private fun next(): ByteArray? = synchronized(monitor) {
        while (isOpen) {
            if (owed >= ACK_EVERY || owed > 0 && nowMillis() - owedSince >= ACK_WAIT) {
                val count = owed
                owed = 0
                return Frame.bytes(Frame.ACK, ByteBuffer.allocate(4).putInt(count).array())
            }
            control.removeFirstOrNull()?.let { return it }
            val first = waiting.firstOrNull()
            if (first != null && (underWay == 0 || underWay + first.size <= window)) {
                waiting.removeFirst()
                if (underWay == 0) moved = nowMillis()
                underWay += first.size
                return Frame.bytes(Frame.DATA, first)
            }
            monitor.wait(ACK_WAIT)
        }
        null
    }

    private fun write(type: Char, body: ByteArray) = output.write(Frame.bytes(type, body))

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        synchronized(monitor) { monitor.notifyAll() }
        release()
    }

    companion object {
        const val LOW_ENERGY = "le"
        const val CLASSIC = "classic"
        private const val VERSION: Byte = 1
        private const val MAX_WAITING = 24
        private const val ACK_EVERY = 4 * 1024
        private const val ACK_WAIT = 200L
        private const val STALL = 20_000L
    }
}

/// A paired device: a port on 127.0.0.1 that the device tunnel takes for the
/// device's address, and the Bluetooth link of the moment behind it. The port
/// outlives a short break and the change to a faster link, and so does the
/// tunnel's connection.
internal class BluetoothPeer(
    val id: String,
    private val node: TunnelNode,
    private val events: Events,
) : BluetoothLink.Owner {
    interface Events {
        fun linked(peer: BluetoothPeer)
        fun control(peer: BluetoothPeer, frame: Frame)
        fun measured(peer: BluetoothPeer, link: BluetoothLink)
        fun ended(peer: BluetoothPeer)
    }

    @Volatile private var port: DatagramSocket? = null
    @Volatile private var nodePort = 0
    @Volatile var link: BluetoothLink? = null
        private set
    private var brokenAt = 0L

    /// False when the tunnel does not run or knows no such paired device.
    fun attach(next: BluetoothLink): Boolean {
        val old: BluetoothLink?
        synchronized(this) {
            val socket = port ?: DatagramSocket(0, LOOPBACK)
            nodePort = node.join(id, socket.localPort)
            if (nodePort == 0) {
                port = null
                socket.close()
                return false
            }
            if (port == null) {
                port = socket
                thread(name = "bluetooth-port", isDaemon = true) { carry(socket) }
            }
            old = link
            link = next
        }
        old?.close()
        next.start(this)
        events.linked(this)
        return true
    }

    /// What the tunnel sends to this device, until the port closes.
    private fun carry(socket: DatagramSocket) {
        val packet = DatagramPacket(ByteArray(MAX_DATAGRAM), MAX_DATAGRAM)
        while (!socket.isClosed) {
            try {
                packet.length = MAX_DATAGRAM
                socket.receive(packet)
            } catch (_: IOException) {
                continue
            }
            // Another app can send to a port on this phone too.
            if (packet.port != nodePort || !packet.address.isLoopbackAddress) continue
            link?.offer(packet.data.copyOf(packet.length))
        }
    }

    override fun data(body: ByteArray) {
        try {
            port?.send(DatagramPacket(body, body.size, LOOPBACK, nodePort))
        } catch (_: IOException) {
            // Lost, as on any network: the tunnel sends it again.
        } catch (_: IllegalArgumentException) {
            // The tunnel stopped meanwhile and has no port.
        }
    }

    override fun control(link: BluetoothLink, frame: Frame) {
        if (link === this.link) events.control(this, frame)
    }

    override fun measured(link: BluetoothLink) {
        if (link === this.link) events.measured(this, link)
    }

    override fun ended(link: BluetoothLink) {
        synchronized(this) {
            if (link !== this.link) return
            this.link = null
            brokenAt = nowMillis()
        }
        events.ended(this)
    }

    /// Every few seconds: a tunnel that started again learns the port, a dead
    /// link is closed, and a port nobody came back to is given up.
    fun tick() {
        val now = link
        if (now != null) {
            if (now.stalled()) return now.close()
            val open = synchronized(this) {
                nodePort = port?.let { node.join(id, it.localPort) } ?: 0
                nodePort != 0
            }
            if (!open) close()
        } else synchronized(this) {
            if (link == null && port != null && nowMillis() - brokenAt > GRACE) close()
        }
    }

    fun close() {
        val old: BluetoothLink?
        synchronized(this) {
            old = link
            link = null
            port?.let {
                node.join(id, 0)
                it.close()
            }
            port = null
        }
        old?.close()
        if (old != null) events.ended(this)
    }

    companion object {
        val LOOPBACK: InetAddress = InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))
        private const val MAX_DATAGRAM = 32 * 1024
        private const val GRACE = 15_000L
    }
}

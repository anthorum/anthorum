package org.anthorum.app

import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.SocketTimeoutException
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/// The part of Bluetooth sync that needs no radio: two phones, each with a
/// stand-in for the device tunnel, joined by pipes instead of Bluetooth.
class BluetoothLinkTest {
    /// The device tunnel of one phone: a port that sends and takes datagrams.
    private class Tunnel(var paired: Boolean = true) : TunnelNode {
        val port = DatagramSocket(0, BluetoothPeer.LOOPBACK).apply { soTimeout = 5_000 }
        @Volatile var bridge = 0

        override fun join(peer: String, port: Int): Int {
            bridge = if (paired) port else 0
            return if (paired) this.port.localPort else 0
        }

        override fun routeOf(peer: String) = "offline"

        fun send(body: ByteArray) = port.send(DatagramPacket(body, body.size, BluetoothPeer.LOOPBACK, bridge))

        fun receive(): ByteArray {
            val packet = DatagramPacket(ByteArray(4096), 4096)
            port.receive(packet)
            return packet.data.copyOf(packet.length)
        }
    }

    private class Events : BluetoothPeer.Events {
        @Volatile var linked = 0
        @Volatile var ended = 0
        val told = java.util.concurrent.LinkedBlockingQueue<Frame>()
        override fun linked(peer: BluetoothPeer) { linked++ }
        override fun control(peer: BluetoothPeer, frame: Frame) { told.add(frame) }
        override fun measured(peer: BluetoothPeer, link: BluetoothLink) {}
        override fun ended(peer: BluetoothPeer) { ended++ }
    }

    /// A pipe wakes its reader once a second, unless it is flushed.
    private class Pipe : PipedOutputStream() {
        override fun write(b: ByteArray) {
            super.write(b)
            flush()
        }
    }

    private val here = Tunnel()
    private val there = Tunnel()
    private val eventsHere = Events()
    private val eventsThere = Events()
    private val peerThere = BluetoothPeer("there", here, eventsHere)
    private val peerHere = BluetoothPeer("here", there, eventsThere)

    @After fun close() {
        peerThere.close()
        peerHere.close()
        here.port.close()
        there.port.close()
    }

    private fun links(kind: String): Pair<BluetoothLink, BluetoothLink> {
        val toThere = Pipe()
        val toHere = Pipe()
        val inThere = PipedInputStream(toThere, 256 * 1024)
        val inHere = PipedInputStream(toHere, 256 * 1024)
        val release = {
            toThere.close()
            toHere.close()
        }
        return BluetoothLink(kind, inHere, toThere, 24 * 1024, release) to
            BluetoothLink(kind, inThere, toHere, 24 * 1024, release)
    }

    private fun attach(kind: String = BluetoothLink.LOW_ENERGY) {
        val (a, b) = links(kind)
        assertTrue(peerThere.attach(a))
        assertTrue(peerHere.attach(b))
    }

    private fun assertCarries(text: String) {
        here.send(text.toByteArray())
        assertEquals(text, String(there.receive()))
        there.send("$text back".toByteArray())
        assertEquals("$text back", String(here.receive()))
    }

    private fun waitFor(what: () -> Boolean) {
        val end = nowMillis() + 5_000
        while (!what()) {
            if (nowMillis() > end) fail("waited in vain")
            Thread.sleep(10)
        }
    }

    @Test fun carriesDatagramsBothWays() {
        attach()
        assertCarries("one")
        // Far more than may be under way at once.
        for (i in 0 until 300) {
            val body = ByteArray(1200) { (it + i).toByte() }
            here.send(body)
            assertArrayEquals(body, there.receive())
        }
    }

    @Test fun thePortOutlivesAChangeOfLink() {
        attach()
        assertCarries("low energy")
        val port = here.bridge
        attach(BluetoothLink.CLASSIC)
        assertCarries("classic")
        assertEquals(port, here.bridge)
        assertEquals(BluetoothLink.CLASSIC, peerThere.link?.kind)
        assertEquals(0, eventsHere.ended)

        peerThere.link!!.close()
        waitFor { peerThere.link == null && peerHere.link == null }
        assertEquals(1, eventsHere.ended)
        attach()
        assertCarries("again")
        assertEquals(port, here.bridge)
    }

    @Test fun aTunnelThatRestartsLearnsThePortAgain() {
        attach()
        here.bridge = 0
        peerThere.tick()
        assertCarries("after a restart")
        // A device that is no longer paired loses its link.
        here.paired = false
        peerThere.tick()
        assertNull(peerThere.link)
        waitFor { eventsThere.ended == 1 }
    }

    @Test fun anUnpairedDeviceGetsNoLink() {
        here.paired = false
        val (a, _) = links(BluetoothLink.LOW_ENERGY)
        assertFalse(peerThere.attach(a))
        assertEquals(0, eventsHere.linked)
    }

    @Test fun anotherAppCannotSendThroughThePort() {
        attach()
        DatagramSocket(0, BluetoothPeer.LOOPBACK).use {
            val body = "stranger".toByteArray()
            it.send(DatagramPacket(body, body.size, BluetoothPeer.LOOPBACK, here.bridge))
        }
        there.port.soTimeout = 500
        try {
            fail("arrived: ${String(there.receive())}")
        } catch (_: SocketTimeoutException) {
        }
    }

    @Test fun sendsNoMoreThanTheOtherSideTookIn() {
        val toThere = Pipe()
        val sent = PipedInputStream(toThere, 256 * 1024)
        val silent = PipedInputStream(PipedOutputStream())
        val link = BluetoothLink(BluetoothLink.LOW_ENERGY, silent, toThere, 24 * 1024) { toThere.close() }
        assertTrue(peerThere.attach(link))
        repeat(200) {
            here.send(ByteArray(1200))
            Thread.sleep(1)
        }
        Thread.sleep(300)
        assertTrue("${sent.available()}", sent.available() in 20_000..25_000)
    }

    @Test fun tellsTheOtherPhone() {
        attach()
        peerThere.link!!.tell(Frame.NAME, "Pixel".toByteArray())
        val frame = eventsThere.told.poll(5, java.util.concurrent.TimeUnit.SECONDS)!!
        assertEquals(Frame.NAME, frame.type)
        assertEquals("Pixel", String(frame.body))
    }

    @Test fun strayBytesEndTheLink() {
        val toHere = PipedOutputStream()
        val link = BluetoothLink(
            BluetoothLink.LOW_ENERGY, PipedInputStream(toHere), PipedOutputStream(), 1024,
        ) {}
        assertTrue(peerThere.attach(link))
        toHere.write(byteArrayOf(0, 0, 0, 0))
        toHere.flush()
        waitFor { eventsHere.ended == 1 }
    }

    @Test fun saysHelloOnce() {
        val (a, b) = links(BluetoothLink.LOW_ENERGY)
        val tag = BluetoothTag.of("here", 7)
        a.hello(tag)
        assertArrayEquals(tag, b.readHello())
    }

    @Test fun onlyAPairedDeviceKnowsWhoseTagItIs() {
        val tag = BluetoothTag.of("a", 1000)
        assertEquals("a", BluetoothTag.owner(tag, listOf("b", "a"), 1000))
        // Clocks an hour apart.
        assertEquals("a", BluetoothTag.owner(tag, listOf("b", "a"), 1004))
        assertNull(BluetoothTag.owner(tag, listOf("b", "a"), 1005))
        assertNull(BluetoothTag.owner(tag, listOf("b", "c"), 1000))
        assertFalse(tag.contentEquals(BluetoothTag.of("a", 1001)))
    }

    @Test fun measuresOnlyWhileBytesGo() {
        var now = 0L
        val meter = SpeedMeter { now }
        repeat(20) {
            meter.add(4096)
            now += 100
        }
        assertEquals(40_960, meter.speed)
        // A pause between two notes does not make the line slower.
        now += 60_000
        repeat(20) {
            meter.add(4096)
            now += 100
        }
        assertEquals(40_960, meter.speed)
    }
}

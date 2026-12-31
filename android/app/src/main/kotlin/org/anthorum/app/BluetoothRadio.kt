package org.anthorum.app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import androidx.annotation.RequiresApi
import java.io.IOException
import java.nio.ByteBuffer
import java.util.Timer
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.schedule
import kotlin.concurrent.thread

/// Android's Bluetooth, both kinds: calling out, looking, answering and
/// connecting. It decides nothing: [BluetoothSync] does. Every call needs the
/// permissions [BluetoothBridge] asked for.
@SuppressLint("MissingPermission")
@RequiresApi(Build.VERSION_CODES.Q)
internal class BluetoothRadio(
    private val context: Context,
    private val adapter: BluetoothAdapter,
    private val events: Events,
) {
    interface Events {
        /// A phone with this app is near and calls out [tag]; it answers on [channel].
        fun seen(device: BluetoothDevice, channel: Int, tag: ByteArray)

        /// Another phone connected to this one.
        fun arrived(socket: BluetoothSocket, kind: String)
        fun failed(what: String)
    }

    @Volatile private var lowEnergy: BluetoothServerSocket? = null
    @Volatile private var classic: BluetoothServerSocket? = null
    @Volatile private var calling: AdvertiseCallback? = null
    private var called: ByteArray? = null
    @Volatile private var looking: ScanCallback? = null
    private var lookingSince = 0L
    private val lookStarts = ArrayDeque<Long>()
    private var search: BroadcastReceiver? = null
    private val watch = Timer("bluetooth-watch", true)

    /// Answers phones that connect. Safe to call again.
    @Synchronized fun listen(withLowEnergy: Boolean) {
        if (withLowEnergy && lowEnergy == null) {
            lowEnergy = open("Low Energy") { adapter.listenUsingInsecureL2capChannel() }
            lowEnergy?.let { socket -> accept(socket, BluetoothLink.LOW_ENERGY) { synchronized(this) { if (lowEnergy === socket) lowEnergy = null } } }
        }
        if (classic == null) {
            classic = open("classic") {
                adapter.listenUsingInsecureRfcommWithServiceRecord("Anthorum sync", SERVICE)
            }
            classic?.let { socket -> accept(socket, BluetoothLink.CLASSIC) { synchronized(this) { if (classic === socket) classic = null } } }
        }
    }

    private fun open(what: String, make: () -> BluetoothServerSocket): BluetoothServerSocket? = try {
        make()
    } catch (e: IOException) {
        events.failed("$what: ${e.message}")
        null
    }

    private fun accept(server: BluetoothServerSocket, kind: String, ended: () -> Unit) {
        thread(name = "bluetooth-$kind", isDaemon = true) {
            try {
                while (true) events.arrived(server.accept(), kind)
            } catch (_: IOException) {
                // Closed here, or Bluetooth was switched off.
            } finally {
                runCatching { server.close() }
                ended()
            }
        }
    }

    /// Calls out [tag], so that paired phones nearby connect; null stops.
    fun callOut(tag: ByteArray?) {
        val channel = lowEnergy?.psm
        if (tag == null || channel == null) return stopCalling()
        if (calling != null && called.contentEquals(tag)) return
        stopCalling()
        val advertiser = adapter.bluetoothLeAdvertiser ?: return
        val callback = object : AdvertiseCallback() {
            override fun onStartFailure(errorCode: Int) {
                if (calling === this) calling = null
                events.failed("calling out $errorCode")
            }
        }
        advertiser.startAdvertising(
            AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .setConnectable(true)
                .build(),
            AdvertiseData.Builder().addServiceUuid(MARK).build(),
            // Too long for the first piece beside the service's own id.
            AdvertiseData.Builder().addServiceData(
                MARK, ByteBuffer.allocate(2 + tag.size).putShort(channel.toShort()).put(tag).array(),
            ).build(),
            callback,
        )
        calling = callback
        called = tag
    }

    private fun stopCalling() {
        calling?.let { runCatching { adapter.bluetoothLeAdvertiser?.stopAdvertising(it) } }
        calling = null
        called = null
    }

    val isLooking get() = looking != null

    /// Looks for phones that call out, or stops.
    fun look(on: Boolean) {
        val now = nowMillis()
        // Android turns a long search down until it finds nothing.
        if (looking != null && (!on || now - lookingSince > LOOK_AGAIN)) {
            looking?.let { runCatching { adapter.bluetoothLeScanner?.stopScan(it) } }
            looking = null
        }
        if (!on || looking != null) return
        // A sixth start within 30 seconds is silently ignored.
        while (lookStarts.isNotEmpty() && now - lookStarts.first() > 31_000) lookStarts.removeFirst()
        if (lookStarts.size >= 4) return
        val scanner = adapter.bluetoothLeScanner ?: return
        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                val data = result.scanRecord?.getServiceData(MARK) ?: return
                if (data.size < 2 + BluetoothTag.SIZE) return
                val channel = ByteBuffer.wrap(data).short.toInt() and 0xFFFF
                events.seen(result.device, channel, data.copyOfRange(2, 2 + BluetoothTag.SIZE))
            }

            override fun onScanFailed(errorCode: Int) {
                if (looking === this) looking = null
                events.failed("looking $errorCode")
            }
        }
        lookStarts.addLast(now)
        lookingSince = now
        looking = callback
        scanner.startScan(
            listOf(ScanFilter.Builder().setServiceUuid(MARK).build()),
            ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_BALANCED).build(),
            callback,
        )
    }

    /// Connects to a phone that calls out. Takes seconds: not on the main thread.
    fun dialLowEnergy(device: BluetoothDevice, channel: Int): BluetoothLink {
        // The plain connection under the channel can ask for the fast radio mode.
        val under = Underlying()
        val gatt = device.connectGatt(context, false, under, BluetoothDevice.TRANSPORT_LE)
            ?: throw IOException("No connection")
        try {
            under.await()
            gatt.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
            if (adapter.isLe2MPhySupported) {
                gatt.setPreferredPhy(
                    BluetoothDevice.PHY_LE_2M_MASK, BluetoothDevice.PHY_LE_2M_MASK,
                    BluetoothDevice.PHY_OPTION_NO_PREFERRED,
                )
            }
            return connect(device.createInsecureL2capChannel(channel), BluetoothLink.LOW_ENERGY) {
                runCatching { gatt.disconnect() }
                runCatching { gatt.close() }
            }
        } catch (e: Exception) {
            runCatching { gatt.disconnect() }
            runCatching { gatt.close() }
            throw e
        }
    }

    fun dialClassic(address: String): BluetoothLink {
        // A search takes most of the radio's time.
        stopSearch()
        val device = adapter.getRemoteDevice(address)
        return connect(device.createInsecureRfcommSocketToServiceRecord(SERVICE), BluetoothLink.CLASSIC) {}
    }

    private fun connect(socket: BluetoothSocket, kind: String, release: () -> Unit): BluetoothLink {
        try {
            within(socket) { socket.connect() }
        } catch (e: IOException) {
            runCatching { socket.close() }
            throw e
        }
        return link(socket, kind, release)
    }

    fun link(socket: BluetoothSocket, kind: String, release: () -> Unit = {}) = BluetoothLink(
        kind, socket.inputStream, socket.outputStream,
        if (kind == BluetoothLink.CLASSIC) 64 * 1024 else 24 * 1024,
    ) {
        runCatching { socket.close() }
        release()
    }

    /// [work] on [socket], which closes when that takes too long: a Bluetooth
    /// socket has no time limit of its own.
    fun <T> within(socket: AutoCloseable, work: () -> T): T {
        val end = watch.schedule(PATIENCE) { runCatching { socket.close() } }
        try {
            return work()
        } finally {
            end.cancel()
        }
    }

    /// Looks for a phone that can be seen under [name] with classic Bluetooth;
    /// [found] gets its address, and each other one with that name.
    fun searchClassic(name: String, found: (String) -> Unit) {
        stopSearch()
        val told = mutableSetOf<String>()
        val receiver = object : BroadcastReceiver() {
            @Suppress("DEPRECATION")
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == BluetoothAdapter.ACTION_DISCOVERY_FINISHED) return stopSearch()
                val device = intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE)
                    ?: return
                val called = intent.getStringExtra(BluetoothDevice.EXTRA_NAME) ?: device.name
                if (called == name && told.add(device.address)) found(device.address)
            }
        }
        val filter = IntentFilter(BluetoothDevice.ACTION_FOUND).apply {
            addAction(BluetoothDevice.ACTION_NAME_CHANGED)
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
        }
        // Sent by Android's Bluetooth, which is another app to Android itself;
        // no other app may send these.
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        synchronized(this) { search = receiver }
        if (!adapter.startDiscovery()) {
            events.failed("search for classic Bluetooth")
            stopSearch()
        }
    }

    private fun stopSearch() {
        val old = synchronized(this) { search.also { search = null } } ?: return
        runCatching { context.unregisterReceiver(old) }
        runCatching { adapter.cancelDiscovery() }
    }

    /// Everything off; [listen], [callOut] and [look] start it again.
    @Synchronized fun stop() {
        look(false)
        stopCalling()
        stopSearch()
        runCatching { lowEnergy?.close() }
        runCatching { classic?.close() }
        lowEnergy = null
        classic = null
    }

    private class Underlying : BluetoothGattCallback() {
        private val answered = CountDownLatch(1)
        @Volatile private var connected = false

        fun await() {
            answered.await(PATIENCE, TimeUnit.MILLISECONDS)
            if (!connected) throw IOException("No connection")
        }

        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            connected = status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED
            answered.countDown()
            if (!connected) Log.i(BluetoothSync.TAG, "Low Energy connection ended: $status")
        }
    }

    private companion object {
        val SERVICE: UUID = UUID.fromString("7d1f6c1e-3a52-4c0b-9a55-6e0b8d5f2a41")
        val MARK = ParcelUuid(SERVICE)
        const val PATIENCE = 12_000L
        const val LOOK_AGAIN = 20 * 60 * 1000L
    }
}

package org.anthorum.app

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import android.widget.Toast
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    companion object {
        /// Read by [VaultSyncWorker]; same process, so a volatile flag is enough.
        @Volatile
        var foreground = false

        /// True from engine setup until destroy: a cold launch is "the app"
        /// before its first onResume, which a starting worker would miss.
        @Volatile
        var alive = false

        const val RECORD_ACTION = "org.anthorum.app.RECORD"

        private const val SHARES = "waiting_shares"

        /// The files of the activities that are there now. A share can open one
        /// of its own inside the other app, beside the one the launcher started.
        private val sharesInUse = mutableSetOf<String>()
    }

    private external fun initP2p(context: android.content.Context): Boolean

    /// iroh needs the Android context (for DNS) before the P2P node starts, in
    /// every package. Lazy, so startup does not load the library early; a build
    /// without the `p2p` feature has no such symbol and reports false.
    private val p2pReady by lazy {
        try {
            System.loadLibrary("typst_flutter")
            initP2p(applicationContext)
        } catch (e: UnsatisfiedLinkError) { false }
    }

    /// Android drops incoming multicast without this, so the phone could not
    /// find paired computers by mDNS on a router with no internet. Held only
    /// once the P2P node is asked for, released with the activity.
    private var multicastLock: android.net.wifi.WifiManager.MulticastLock? = null

    private fun holdMulticast() {
        if (multicastLock != null) return
        try {
            val wifi = applicationContext.getSystemService(WIFI_SERVICE)
                as? android.net.wifi.WifiManager ?: return
            multicastLock = wifi.createMulticastLock("tylog-p2p-mdns").apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: SecurityException) {
            multicastLock = null
        }
    }

    private external fun networkChanged()

    private var networkWatch: android.net.ConnectivityManager.NetworkCallback? = null

    /// Android hides network changes from native code, so the P2P node hears
    /// of them here: another Wi-Fi, mobile data, or new addresses on the same.
    private fun followNetwork() {
        if (networkWatch != null) return
        val networks = getSystemService(CONNECTIVITY_SERVICE)
            as? android.net.ConnectivityManager ?: return
        val watch = object : android.net.ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: android.net.Network) = tell()
            override fun onLost(network: android.net.Network) = tell()
            override fun onLinkPropertiesChanged(
                network: android.net.Network,
                properties: android.net.LinkProperties,
            ) = tell()

            private fun tell() {
                // A library from before this call has no such function.
                try { networkChanged() } catch (e: UnsatisfiedLinkError) {}
            }
        }
        try {
            networks.registerDefaultNetworkCallback(watch)
            networkWatch = watch
        } catch (e: RuntimeException) {
            android.util.Log.w("Anthorum", "No word of network changes", e)
        }
    }

    private lateinit var safBridge: SafBridge
    private lateinit var shareChannel: MethodChannel
    private lateinit var screenshotsBridge: ScreenshotsBridge
    private lateinit var powerBridge: PowerBridge
    private lateinit var networkBridge: NetworkBridge
    private lateinit var exitReports: ExitReports
    private lateinit var bluetoothBridge: BluetoothBridge
    private lateinit var appUpdater: AppUpdater
    private var sharesFile = "$SHARES.json"
    // Not in the cache, which Android may empty.
    private val shares = WaitingShares { File(noBackupFilesDir, sharesFile) }

    private fun newSharesFile() = "$SHARES-${UUID.randomUUID()}.json"

    private fun sharesFiles() = noBackupFilesDir.listFiles { file ->
        file.name.startsWith(SHARES) && file.name.endsWith(".json")
    }.orEmpty().toList()

    /// The files of shares. Not in the cache either: a kept one may wait for long.
    private val sharedFolder get() = File(noBackupFilesDir, "shared")

    /// Deletes files copied more than a day ago that no share waits for. Older
    /// versions of the app copied them into the cache.
    private fun clearOldShares() {
        val waiting = shares.files
        shareWorker.execute {
            val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
            // Also what another activity waits for: its file names the folder.
            val kept = sharesFiles().joinToString { runCatching { it.readText() }.getOrDefault("") }
            listOf(sharedFolder, File(cacheDir, "shared")).flatMap { it.listFiles().orEmpty().toList() }
                .filter { old ->
                    old.lastModified() < cutoff && old.name !in kept && waiting.none { it.startsWith(old) }
                }.forEach { it.deleteRecursively() }
        }
    }

    /// False when the intent that started the app was dealt with before.
    private var newIntent = true

    /// Android closed the app in the background and starts it again.
    private var comesBack = false
    private val shareWorker = Executors.newSingleThreadExecutor()

    /// Power-button assistant (ASSIST) or `am start -a org.anthorum.app.RECORD`:
    /// the Dart side opens the recorder, which starts recording at once.
    private fun receiveRecord(intent: Intent?) {
        if (intent?.action != Intent.ACTION_ASSIST && intent?.action != RECORD_ACTION) return
        intent.action = null
        enqueueShare(mapOf("action" to "record"))
    }

    /// Only a file another app hands over is read: no `file:` address and none
    /// of this app's own files, which another app could name but not open.
    private fun fromAnotherApp(uri: Uri): Boolean {
        val authority = uri.authority?.substringAfterLast('@') ?: return false
        return uri.scheme == "content" &&
            packageManager.resolveContentProvider(authority, 0)?.packageName != packageName
    }

    @Suppress("DEPRECATION")
    private fun receiveShare(intent: Intent?) {
        if (intent == null || (intent.action != Intent.ACTION_SEND &&
                intent.action != Intent.ACTION_SEND_MULTIPLE &&
                intent.action != Intent.ACTION_VIEW)) return
        // ACTION_VIEW: "Open with Anthorum" on a file, such as a .anthorumshare a
        // messenger received; the Dart side opens shares and offers the rest.
        val streams = if (intent.action == Intent.ACTION_VIEW) {
            listOfNotNull(intent.data)
        } else if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        } else {
            listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        val title = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        val intentMime = intent.type
        val referrerPackage = referrer?.takeIf { it.scheme == "android-app" }?.host
        intent.action = null
        val copy = shares.copyStarted(files = streams.isNotEmpty())
        // Of a share that is read again after the app was closed.
        val answered = shares.answered
        clearOldShares()
        shareWorker.execute {
            val root = sharedFolder
            var copied = 0
            for ((part, uri) in streams.withIndex()) {
                if (part in answered) {
                    copied++
                    continue
                }
                val directory = File(root, UUID.randomUUID().toString())
                try {
                    require(fromAnotherApp(uri)) { "Not a file from another app" }
                    val mime = contentResolver.getType(uri) ?: intentMime ?: "application/octet-stream"
                    val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
                    val fallback = "shared" + (extension?.let { ".$it" } ?: "")
                    val displayName = contentResolver.query(
                        uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
                    )?.use { cursor ->
                        if (cursor.moveToFirst()) cursor.getString(0) else null
                    }
                    val name = displayName?.replace(Regex("[\\\\/\\p{Cntrl}]"), "_")
                        ?.trim()?.takeIf { it.isNotEmpty() && it != "." && it != ".." }
                        ?: fallback
                    // Telegram names a voice message by its bare stem: keep the
                    // type visible to the Dart side by the MIME extension.
                    val named = if (name.contains('.') || extension == null) name else "$name.$extension"
                    check(directory.mkdirs()) { "Could not create shared file directory" }
                    val file = File(directory, named)
                    contentResolver.openInputStream(uri).use { input ->
                        checkNotNull(input) { "Could not open shared file" }
                        file.outputStream().use { output -> input.copyTo(output) }
                    }
                    val payload = mutableMapOf("path" to file.path, "name" to named, "mime" to mime)
                    text?.let { payload["text"] = it }
                    // Huawei's chooser hides the sender (referrer null or the chooser
                    // itself); the file provider authority still names the app.
                    val from = referrerPackage?.takeUnless {
                        it == "android" || it.startsWith("com.huawei.android.internal")
                    } ?: uri.authority
                    from?.let { payload["referrer"] = it }
                    copied++
                    runOnUiThread { enqueueShare(payload, copy, part) }
                } catch (error: Exception) {
                    directory.deleteRecursively()
                    Log.w("Anthorum", "Could not copy shared file", error)
                    runOnUiThread {
                        Toast.makeText(this, R.string.share_failed, Toast.LENGTH_LONG).show()
                    }
                }
            }
            // The text came with the files: it stays when none could be read.
            if (streams.isNotEmpty() && copied == 0 && text != null) {
                runOnUiThread { enqueueText(text, title, referrerPackage, copy) }
            }
            runOnUiThread {
                shares.copyEnded(copy)
                // The Dart side asks once more, also when nothing arrived.
                shareAvailable()
            }
        }
        if (streams.isEmpty() && intentMime == "text/plain" && text != null) {
            enqueueText(text, title, referrerPackage, copy)
        }
    }

    private fun enqueueText(text: String, title: String?, from: String?, copy: Any?) {
        val payload = mutableMapOf("text" to text)
        title?.let { payload["title"] = it }
        from?.let { payload["referrer"] = it }
        enqueueShare(payload, copy)
    }

    private fun enqueueShare(payload: Map<String, String>, copy: Any? = null, part: Int = 0) {
        shares.add(payload, copy, part)
        shareAvailable()
    }

    private fun shareAvailable() {
        if (::shareChannel.isInitialized) shareChannel.invokeMethod("shareAvailable", null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before super: it sets up the engine, which reads the intent. Android
        // gives an old intent again when the app comes back from the recent
        // apps or after it was closed in the background.
        if (savedInstanceState != null) {
            comesBack = true
            savedInstanceState.getString(SHARES)?.let { sharesFile = it }
            newIntent = shares.restore(savedInstanceState)
            Log.i("Anthorum", "Shares still waiting: ${shares.size}")
            if (shares.lost) Toast.makeText(this, R.string.share_failed, Toast.LENGTH_LONG).show()
        } else {
            sharesFile = newSharesFile()
            // The person closed the app before these were saved.
            shares.takeOver(sharesFiles().filter { it.name !in sharesInUse })
            if (((intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) newIntent = false
        }
        sharesInUse.add(sharesFile)
        // Android doesn't empty this folder by itself.
        clearOldShares()
        super.onCreate(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString(SHARES, sharesFile)
        shares.save(outState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (::appUpdater.isInitialized && appUpdater.onStatus(intent)) return
        setIntent(intent)
        receiveShare(intent)
        receiveRecord(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        alive = true
        safBridge = SafBridge(this, flutterEngine.dartExecutor.binaryMessenger, activity = this)
        appUpdater = AppUpdater(this, flutterEngine.dartExecutor.binaryMessenger)
        screenshotsBridge = ScreenshotsBridge(this, flutterEngine.dartExecutor.binaryMessenger, this)
        powerBridge = PowerBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        networkBridge = NetworkBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        exitReports = ExitReports(this, flutterEngine.dartExecutor.binaryMessenger)
        bluetoothBridge = BluetoothBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.anthorum.app/share")
        shareChannel.setMethodCallHandler { call, result ->
            if (call.method == "getPendingShare") result.success(shares.next())
            else if (call.method == "keepShare") {
                shares.keep(call.arguments as String)
                result.success(null)
            }
            else if (call.method == "shareSaved") {
                shares.saved(call.arguments as String)
                result.success(null)
            }
            else if (call.method == "initP2p") {
                if (p2pReady) {
                    holdMulticast()
                    followNetwork()
                }
                result.success(p2pReady)
            }
            else if (call.method == "deviceName") {
                // The name the owner gave the phone (Settings > About phone),
                // else its model, so paired devices tell phones apart.
                val given = if (android.os.Build.VERSION.SDK_INT >= 25)
                    android.provider.Settings.Global.getString(
                        contentResolver,
                        android.provider.Settings.Global.DEVICE_NAME,
                    )
                else null
                val model = android.os.Build.MODEL.orEmpty()
                val maker = android.os.Build.MANUFACTURER.orEmpty()
                    .replaceFirstChar { it.uppercase() }
                val fallback = if (model.startsWith(maker, ignoreCase = true)) model
                    else "$maker $model".trim()
                result.success(given?.takeIf { it.isNotBlank() } ?: fallback)
            }
            else result.notImplemented()
        }
        if (newIntent) receiveShare(intent)
        // A recording never starts by itself when the app comes back.
        if (newIntent && !comesBack) receiveRecord(intent)
        BackgroundSync.schedulePeriodic(this)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (::safBridge.isInitialized && safBridge.onActivityResult(requestCode, resultCode, data)) return
        if (::bluetoothBridge.isInitialized && bluetoothBridge.onActivityResult(requestCode, resultCode)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (::screenshotsBridge.isInitialized &&
            screenshotsBridge.onPermissionResult(requestCode, grantResults)) return
        if (::bluetoothBridge.isInitialized && bluetoothBridge.onPermissionResult(requestCode)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onResume() {
        super.onResume()
        foreground = true
        SafBridge.forgetListings()
    }

    override fun onPause() {
        foreground = false
        super.onPause()
    }

    override fun onDestroy() {
        alive = false
        sharesInUse.remove(sharesFile)
        shares.close(if (isFinishing) ({ File(noBackupFilesDir, newSharesFile()) }) else null)
        shareWorker.shutdown()
        if (::safBridge.isInitialized) safBridge.dispose()
        if (::appUpdater.isInitialized) appUpdater.dispose()
        if (::screenshotsBridge.isInitialized) screenshotsBridge.dispose()
        networkWatch?.let {
            getSystemService(android.net.ConnectivityManager::class.java)
                ?.unregisterNetworkCallback(it)
        }
        networkWatch = null
        multicastLock?.takeIf { it.isHeld }?.release()
        multicastLock = null
        if (::powerBridge.isInitialized) powerBridge.dispose()
        if (::networkBridge.isInitialized) networkBridge.dispose()
        if (::exitReports.isInitialized) exitReports.dispose()
        if (::bluetoothBridge.isInitialized) bluetoothBridge.dispose()
        super.onDestroy()
    }
}

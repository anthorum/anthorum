package org.anthorum.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.Settings
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.withLock

// [activity] is only needed for the picker, its result, and ACTION_VIEW; every
// storage operation runs on [context]'s ContentResolver, which is what lets a
// headless background engine (VaultSyncWorker) host this bridge with no
// Activity at all. [onBackgroundDone] is that host's completion signal.
class SafBridge(
    private val context: Context,
    messenger: BinaryMessenger,
    private val activity: Activity? = null,
    private val onBackgroundDone: ((Boolean) -> Unit)? = null,
) : MethodChannel.MethodCallHandler {
    companion object {
        private const val CHANNEL = "org.anthorum.app/saf"
        private const val PICK_TREE = 4815
        private const val DIRECTORY_MIME = DocumentsContract.Document.MIME_TYPE_DIR

        // Process-wide, not per-instance. Two SafBridge instances live in this
        // process — one for the UI engine (MainActivity) and one for the
        // WorkManager engine (VaultSyncWorker), and there is no android:process
        // splitting them. A per-instance lock serialised each engine against
        // itself and neither against the other, so both could resolve the same
        // path to "absent" and both rename a temp file onto the same name. SAF
        // does not overwrite on rename: the provider de-duplicates, and the
        // loser silently becomes "name (1)".
        //
        // Found as `.anthorum/vault (1).lock` on a real device — the vault lock is
        // the one path both engines write by design, so it surfaced there first,
        // but the same window applies to any note.
        private val storageLock = ReentrantReadWriteLock(true)
        private val syncLocks = ConcurrentHashMap<String, Semaphore>()

        // Shared for the same reason: a write through one instance mints a new
        // document id, and an unshared cache leaves the other instance holding
        // a dead one. Keyed by (tree, path), so instances cannot collide.
        private val uriCache = ConcurrentHashMap<Pair<String, String>, Uri>()

        // The whole-vault recursive listing, and only that one. A changed pass
        // walks the tree four times — sync, the scan, the Typst support-file
        // set, and validation — and on an 11.6k-file vault one walk measured
        // 22 seconds on an A24, because a recursive list is one
        // ContentResolver.query per directory. Ninety seconds of a pass was
        // re-enumerating directories nothing had touched.
        //
        // Restricted to the root recursive listing on purpose: it is the only
        // shape that is asked for repeatedly, and it bounds the cache to a
        // single listing per vault rather than one per directory.
        //
        // Verify every minute: 1,870 directories / 15,456 files take 9.5 s
        // on the P30 and 50 s on the A24 to walk. Only 29 directories have
        // subdirectories, with 1,888 direct-child rows to check for changes.
        // ponytail: an external in-place rewrite in a leaf may not change any
        // directory time; noticed at the 30-minute full walk or on resume.
        // Sync re-hashes before overwriting, so this delays discovery but cannot
        // lose the edit. Shorten the full-walk TTL if that delay matters.
        private const val VERIFY_TTL = 60_000L
        private const val FULL_WALK_TTL = 1_800_000L
        private val forgetListings = java.util.concurrent.atomic.AtomicBoolean()

        // A flag, not a clear(): the caller is the main thread and a walk in
        // progress holds the listing monitor for its whole duration. A walk
        // that began before the flag was set is discarded by the next list.
        fun forgetListings() = forgetListings.set(true)
        internal data class CachedListing(
            val walkedAt: Long,
            val verifiedAt: Long,
            val entries: List<Map<String, Any?>>,
        )
        private val listingCache = ConcurrentHashMap<String, CachedListing>()
        private val dirtyDirectories = mutableMapOf<String, MutableSet<String>>()

        /**
         * Drops every memoised document uri.
         *
         * Only for the instrumented test, which points one tree authority at a
         * fresh directory per case: because the cache is process-wide and keyed
         * by (tree, path), entries would otherwise survive into the next test
         * and resolve to documents that no longer exist. Production never needs
         * this — entries are evicted on our own writes and deletes, and a stale
         * one is caught by the retry in withResolved.
         */
        @androidx.annotation.VisibleForTesting
        internal fun clearUriCache() {
            synchronized(listingCache) {
                uriCache.clear()
                listingCache.clear()
                dirtyDirectories.clear()
            }
        }
    }

    private val resolver = context.contentResolver
    private val mainHandler = Handler(Looper.getMainLooper())
    // Reads fan out; mutations stay on one thread.
    private val readExecutor = Executors.newFixedThreadPool(4)
    private val writeExecutor = Executors.newSingleThreadExecutor()
    private val syncExecutor = Executors.newSingleThreadExecutor()

    // User-initiated reads (audio playback, settings) must not queue behind an index
    // pass's thousands of reads or a sync writer on the fair storageLock.
    private val priorityExecutor = Executors.newFixedThreadPool(2)

    // What the person just typed must not queue behind a sync's writes: the app
    // may be closed seconds after it is left. It still takes the storageLock,
    // and never overtakes a queued write to the same file.
    private val urgentWriteExecutor = Executors.newSingleThreadExecutor()
    private val queuedWrites = ConcurrentHashMap<String, Int>()
    private val heldSyncLocks = mutableMapOf<String, Semaphore>()

    // ...but a mutation must still never be *observed* half-done, which is
    // what the old single executor guaranteed for free. writeAtomic renames
    // the target to `.backup` before renaming the temp into place, and in that
    // window the file does not exist under its own name. A concurrent `list`
    // there makes sync conclude the note was deleted locally and propagate
    // that as a remote delete; a concurrent `stat` returns null and means the
    // same thing. So: readers run in parallel with each other, and never with
    // a writer. Held for one operation, taken in exactly one place
    // (runStorage), so there is no lock ordering to get wrong.
    // Fair: a full-vault scan is a long burst of reads, and a non-fair lock
    // would let it starve the autosave write queued behind it.
    // (Declared in the companion object — shared across engines.)

    private val mutatingMethods = setOf(
        "createDirectory", "write", "append", "delete", "deleteEmptyDirectory", "deleteRoot", "releaseAccess", "import",
    )
    private val channel = MethodChannel(messenger, CHANNEL)

    // Resolving "articles/foo.typ" without this means a full child-directory
    // cursor scan per path segment — enumerating all ~1700 entries of
    // articles/ on every single read. The recursive listing that starts every
    // scan warms this for the whole tree for free (see listInto).
    //
    // ponytail: process-lifetime memo, no size bound — one entry per vault
    // file. Evicted on our own writes/deletes; an external app replacing a
    // file is caught by the retry in withResolved and the existence checks in
    // exists/stat. Add an LRU only if a vault ever gets big enough to care.
    // (Declared in the companion object — shared across engines.)

    private var pendingPick: MethodChannel.Result? = null
    @Volatile private var disposed = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method in setOf(
                "startSyncForeground",
                "updateSyncForeground",
                "stopSyncForeground",
            )
        ) {
            try {
                when (call.method) {
                    "startSyncForeground" -> SyncForegroundService.start(
                        context,
                        call.argument<String>("detail"),
                    )
                    "updateSyncForeground" -> SyncForegroundService.update(
                        call.argument<String>("detail"),
                    )
                    "stopSyncForeground" -> SyncForegroundService.stop(context)
                }
                result.success(null)
            } catch (error: Throwable) {
                result.error(
                    "foreground_sync_error",
                    error.message ?: error.javaClass.simpleName,
                    null,
                )
            }
            return
        }

        if (call.method == "isIgnoringBatteryOptimizations") {
            val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
            result.success(power.isIgnoringBatteryOptimizations(context.packageName))
            return
        }
        if (call.method == "deviceManufacturer") {
            result.success(Build.MANUFACTURER)
            return
        }
        if (call.method == "openBatterySettings") {
            val declared = context.packageManager.getPackageInfo(
                context.packageName, PackageManager.GET_PERMISSIONS,
            ).requestedPermissions.orEmpty()
            val intents = mutableListOf<Intent>()
            if ("android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" in declared) {
                intents.add(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${context.packageName}")))
            }
            intents.add(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            intents.add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${context.packageName}")))
            for (intent in intents) {
                try {
                    if (activity == null) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    (activity ?: context).startActivity(intent)
                    result.success(null)
                    return
                } catch (_: ActivityNotFoundException) {
                    // Some manufacturers omit the standard battery settings screen.
                } catch (_: SecurityException) {
                    // Fall back when the direct exemption request is restricted.
                }
            }
            result.error("battery_settings_unavailable", "Battery settings are unavailable", null)
            return
        }

        if (call.method == "acquireSync") {
            val uri = call.argument<String>("uri") ?: error("Missing tree URI")
            val lock = syncLocks.computeIfAbsent(uri) { Semaphore(1, true) }
            syncExecutor.execute {
                try {
                    lock.acquire()
                    synchronized(heldSyncLocks) {
                        if (disposed) {
                            lock.release()
                        } else {
                            heldSyncLocks[uri] = lock
                            postMain { result.success(null) }
                        }
                    }
                } catch (_: InterruptedException) {
                    postMain { result.error("sync_cancelled", "Sync engine closed", null) }
                }
            }
            return
        }
        if (call.method == "releaseSync") {
            val uri = call.argument<String>("uri") ?: error("Missing tree URI")
            synchronized(heldSyncLocks) { heldSyncLocks.remove(uri)?.release() }
            result.success(null)
            return
        }

        if (call.method == "backgroundDone") {
            onBackgroundDone?.invoke(call.arguments == true)
            result.success(null)
            return
        }

        if (call.method == "scheduleBackgroundSoon") {
            BackgroundSync.runSoon(context)
            result.success(null)
            return
        }

        if (call.method == "cancelBackgroundSoon") {
            BackgroundSync.cancelSoon(context)
            result.success(null)
            return
        }

        if (call.method == "pickTree") {
            if (activity == null) {
                result.error("no_activity", "Folder picker needs a foreground Activity", null)
                return
            }
            if (pendingPick != null) {
                result.error("already_active", "Folder picker is already active", null)
                return
            }
            pendingPick = result
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                    )
                },
                PICK_TREE,
            )
            return
        }

        if (call.method == "hasAccess") {
            val tree = Uri.parse(call.argument<String>("uri") ?: error("Missing tree URI"))
            val granted = resolver.persistedUriPermissions.any {
                it.uri == tree && it.isReadPermission && it.isWritePermission
            }
            result.success(granted)
            return
        }

        if (call.method == "persistAccess") {
            val tree = Uri.parse(call.argument<String>("uri") ?: error("Missing tree URI"))
            try {
                resolver.takePersistableUriPermission(
                    tree,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
                result.success(null)
            } catch (error: Throwable) {
                result.error(
                    "invalid_folder",
                    "This folder cannot provide persistent access: ${error.message}",
                    null,
                )
            }
            return
        }

        if (call.method in setOf("readNow", "existsNow", "listNow")) {
            // No storageLock: settings readers tolerate concurrent atomic writes.
            priorityExecutor.execute {
                try {
                    val tree = Uri.parse(call.argument<String>("uri") ?: error("Missing tree URI"))
                    val value: Any = when (call.method) {
                        "readNow" -> withResolved(tree, path(call), ::read)
                        "listNow" -> list(tree, path(call), call.argument<Boolean>("recursive") == true)
                        else -> resolve(tree, path(call))?.let { document ->
                            documentExists(document) || run {
                                invalidate(tree, path(call))
                                resolve(tree, path(call)) != null
                            }
                        } ?: false
                    }
                    postMain { result.success(value) }
                } catch (error: Throwable) {
                    postMain {
                        result.error("saf_error", error.message ?: error.javaClass.simpleName, null)
                    }
                }
            }
            return
        }

        if (call.method !in setOf(
                "exists", "createDirectory", "list", "stat", "read", "write", "append",
                "delete", "deleteEmptyDirectory", "deleteRoot", "releaseAccess", "hash", "import",
                "materialize", "open",
            )
        ) {
            result.notImplemented()
            return
        }
        runStorage(result, call, call.method in mutatingMethods) {
            val tree = Uri.parse(call.argument<String>("uri") ?: error("Missing tree URI"))
            when (call.method) {
                // A cached uri can outlive its document, so existence is
                // answered by querying the document, not by having found a
                // cache entry for it.
                "exists" -> resolve(tree, path(call))?.let { document ->
                    documentExists(document) || run {
                        invalidate(tree, path(call))
                        resolve(tree, path(call)) != null
                    }
                } ?: false
                "createDirectory" -> ensureDirectory(tree, path(call)).let { null }
                "list" -> list(
                    tree,
                    path(call),
                    call.argument<Boolean>("recursive") == true,
                )
                // Absent still means null, but a *failure* must never be
                // reported as null: sync reads a null stat as "deleted
                // locally" and would propagate that as a remote delete. So
                // only a stale cache entry is retried; a second failure
                // propagates as an error.
                "stat" -> resolve(tree, path(call))?.let { document ->
                    runCatching { metadata(document) }.getOrElse {
                        invalidate(tree, path(call))
                        resolve(tree, path(call))?.let(::metadata)
                    }
                }
                "read" -> withResolved(tree, path(call), ::read)
                "append" -> append(tree, path(call), call.argument<ByteArray>("bytes") ?: ByteArray(0)).let { null }
                "write" -> writeAtomic(
                    tree,
                    path(call),
                    call.argument<ByteArray>("bytes") ?: ByteArray(0),
                ).let {
                    if (path(call) == ".nomedia") forgetIndexedMedia(tree)
                    null
                }
                "delete", "deleteEmptyDirectory" -> resolve(tree, path(call))
                    ?.let { document ->
                        if (call.method == "deleteEmptyDirectory") {
                            if (!isDirectory(document)) return@let
                            require(path(call).contains('/')) { "Cannot delete a vault root or top-level folder" }
                            val children = DocumentsContract.buildChildDocumentsUriUsingTree(
                                tree, DocumentsContract.getDocumentId(document),
                            )
                            query(children).use { cursor ->
                                if (cursor.moveToFirst()) return@let
                            }
                        }
                        require(DocumentsContract.deleteDocument(resolver, document)) {
                            "Storage provider could not delete the vault item"
                        }
                    }
                    .also { invalidate(tree, path(call)) }
                    .let { null }
                "deleteRoot" -> {
                    val document = root(tree)
                    if (documentExists(document)) {
                        require(DocumentsContract.deleteDocument(resolver, document)) {
                            "Storage provider could not delete the vault folder"
                        }
                    }
                    invalidate(tree, "")
                    null
                }
                "releaseAccess" -> resolver.releasePersistableUriPermission(
                    tree,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                ).also { invalidate(tree, "") }.let { null }
                "hash" -> withResolved(tree, path(call), ::hash)
                "import" -> writeAtomic(
                    tree,
                    path(call),
                    File(call.argument<String>("source") ?: error("Missing source")),
                ).let { null }
                "materialize" -> withResolved(tree, path(call), ::materialize).path
                "open" -> {
                    val document = resolveRequired(tree, path(call))
                    val extension = path(call).substringAfterLast('.', "")
                    val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                        ?: "application/octet-stream"
                    OpenRequest(document, mime)
                }
                else -> null
            }
        }
    }

    private fun runStorage(
        result: MethodChannel.Result,
        call: MethodCall,
        mutating: Boolean,
        work: () -> Any?,
    ) {
        val lock = if (mutating) storageLock.writeLock() else storageLock.readLock()
        val urgent = call.argument<Boolean>("urgent") == true
        val target = "${call.argument<String>("uri")}\n${call.argument<String>("path")}"
        val executor = when {
            !mutating -> if (urgent) priorityExecutor else readExecutor
            urgent && !queuedWrites.containsKey(target) -> urgentWriteExecutor
            else -> writeExecutor
        }
        if (executor === writeExecutor) queuedWrites.merge(target, 1, Int::plus)
        executor.execute {
            try {
                val value = try {
                    lock.withLock { work() }
                } finally {
                    if (executor === writeExecutor) {
                        queuedWrites.computeIfPresent(target) { _, n -> if (n > 1) n - 1 else null }
                    }
                }
                postMain {
                    if (value is OpenRequest) {
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(value.uri, value.mime)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            if (activity == null) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        (activity ?: context).startActivity(intent)
                        result.success(null)
                    } else {
                        result.success(value)
                    }
                }
            } catch (error: Throwable) {
                postMain {
                    result.error("saf_error", error.message ?: error.javaClass.simpleName, null)
                }
            }
        }
    }

    private fun postMain(action: () -> Unit) {
        if (!disposed) mainHandler.post { if (!disposed) action() }
    }

    private data class OpenRequest(val uri: Uri, val mime: String)

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_TREE) return false
        val result = pendingPick ?: return true
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(null)
            return true
        }
        val uri = data.data!!
        readExecutor.execute {
            try {
                val name = displayName(root(uri))
                postMain { result.success(mapOf("uri" to uri.toString(), "name" to name)) }
            } catch (error: Throwable) {
                postMain {
                    result.error(
                        "invalid_folder",
                        "This folder cannot be read: ${error.message}",
                        null,
                    )
                }
            }
        }
        return true
    }

    fun dispose() {
        synchronized(heldSyncLocks) {
            disposed = true
            heldSyncLocks.values.forEach { it.release() }
            heldSyncLocks.clear()
        }
        syncExecutor.shutdownNow()
        priorityExecutor.shutdownNow()
        pendingPick = null
        channel.setMethodCallHandler(null)
        mainHandler.removeCallbacksAndMessages(null)
        readExecutor.shutdownNow()
        writeExecutor.shutdownNow()
        urgentWriteExecutor.shutdownNow()
        // Deliberately not clearing uriCache: it is shared across engines now,
        // so the background engine finishing its work would otherwise throw
        // away the UI engine's warm cache and force a cold child-cursor walk
        // per path segment. Entries are evicted on our own writes and deletes,
        // and a stale one is caught by the retry in withResolved.
    }

    private fun path(call: MethodCall): String = safePath(call.argument<String>("path") ?: "")

    private fun safePath(value: String): String {
        val normalized = value.replace('\\', '/').trim('/')
        require(normalized.split('/').none { it == "." || it == ".." }) { "Unsafe vault path" }
        return normalized
    }

    private fun root(tree: Uri): Uri = DocumentsContract.buildDocumentUriUsingTree(
        tree,
        DocumentsContract.getTreeDocumentId(tree),
    )

    private fun resolveRequired(tree: Uri, path: String): Uri =
        resolve(tree, path) ?: error("Vault item not found: $path")

    private fun cacheKey(tree: Uri, path: String) = tree.toString() to path

    /**
     * Drops [path] and everything beneath it — a deleted folder takes its
     * subtree's document ids with it. An empty path clears the whole vault.
     */
    private fun invalidate(tree: Uri, path: String) {
        val safe = safePath(path)
        val vault = tree.toString()
        // Re-query the touched directory instead of paying another 22-second
        // A24 walk after downloading one note.
        //
        // Bookkeeping this device writes on literally every pass is exempt:
        // the sync trace, the sync state, the index and the search index. They
        // live in the listing, but nothing decides anything from their entries
        // — sync filters them out as internal, and the leftover sweep works on
        // an hour's grace, so a minute of staleness cannot change its answer.
        // Without this exemption a pass invalidated the cache with its own
        // trace write and every pass re-walked the tree, which on an A24 is
        // 22 seconds to learn nothing.
        if (!safe.startsWith(".anthorum") && !safe.startsWith(".tylog") && !safe.startsWith("_index")) {
            synchronized(listingCache) {
                if (safe.isEmpty()) {
                    listingCache.remove(vault)
                    dirtyDirectories.remove(vault)
                } else if (listingCache.containsKey(vault)) {
                    val cached = listingCache.getValue(vault)
                    val entries = cached.entries
                    if (entries.any { it["path"] == safe && it["isDirectory"] == true }) {
                        // Providers can reuse a directory id after delete/create.
                        // Forget its subtree so the parent scan discovers it anew.
                        listingCache[vault] = cached.copy(entries = entries.filterNot {
                            it["path"] == safe || (it["path"] as String).startsWith("$safe/")
                        })
                    }
                    val dirty = dirtyDirectories.getOrPut(vault) { linkedSetOf() }
                    dirty.add(safe.substringBeforeLast('/', ""))
                    if (dirty.size > 64) {
                        listingCache.remove(vault)
                        dirtyDirectories.remove(vault)
                    }
                }
            }
        }
        uriCache.keys.removeAll { (owner, cached) ->
            owner == vault &&
                (safe.isEmpty() || cached == safe || cached.startsWith("$safe/"))
        }
    }

    private fun resolve(tree: Uri, path: String): Uri? {
        val safe = safePath(path)
        if (safe.isEmpty()) return root(tree)
        uriCache[cacheKey(tree, safe)]?.let { return it }
        var current = root(tree)
        var walked = ""
        for (part in safe.split('/')) {
            current = child(tree, current, part) ?: return null
            walked = if (walked.isEmpty()) part else "$walked/$part"
            uriCache[cacheKey(tree, walked)] = current
        }
        return current
    }

    /**
     * Runs [work] against [path]'s document, retrying once against a freshly
     * walked uri if the cached document id turned out to be dead — an external
     * app replacing a file is the case our own invalidation misses.
     */
    private fun <T> withResolved(tree: Uri, path: String, work: (Uri) -> T): T {
        val uri = resolveRequired(tree, path)
        return try {
            work(uri)
        } catch (error: FileNotFoundException) {
            invalidate(tree, path)
            work(resolveRequired(tree, path))
        }
    }

    private fun ensureDirectory(tree: Uri, path: String): Uri {
        var current = root(tree)
        if (path.isEmpty()) return current
        var walked = ""
        for (part in safePath(path).split('/')) {
            walked = if (walked.isEmpty()) part else "$walked/$part"
            val cached = uriCache[cacheKey(tree, walked)]
            if (cached != null) {
                current = cached
                continue
            }
            val existing = child(tree, current, part)
            current = if (existing == null) {
                invalidate(tree, walked)
                DocumentsContract.createDocument(resolver, current, DIRECTORY_MIME, part)
                    ?: error("Could not create folder $part")
            } else {
                require(isDirectory(existing)) { "$part is not a folder" }
                existing
            }
            uriCache[cacheKey(tree, walked)] = current
        }
        return current
    }

    private fun child(tree: Uri, parent: Uri, name: String): Uri? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree,
            DocumentsContract.getDocumentId(parent),
        )
        query(children).use { cursor ->
            val nameColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            while (cursor.moveToNext()) {
                if (cursor.getString(nameColumn) == name) {
                    return DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(idColumn))
                }
            }
        }
        return null
    }

    private fun list(tree: Uri, path: String, recursive: Boolean): List<Map<String, Any?>> {
        val cacheable = recursive && path.isEmpty()
        val key = tree.toString()
        if (cacheable) return synchronized(listingCache) {
            if (forgetListings.getAndSet(false)) {
                listingCache.clear()
                dirtyDirectories.clear()
            }
            listingCache[key]?.let { cached ->
                val now = SystemClock.elapsedRealtime()
                if (now - cached.walkedAt < FULL_WALK_TTL) {
                    try {
                        val dirty = dirtyDirectories[key].orEmpty().toMutableSet()
                        val verify = now - cached.verifiedAt >= VERIFY_TTL
                        if (verify) verifyListing(tree, cached.entries, dirty)
                        check(dirty.size <= 64) { "Too many changed directories" }
                        val patched = patchListing(tree, cached.entries, dirty)
                        listingCache[key] = cached.copy(
                            verifiedAt = if (verify) SystemClock.elapsedRealtime() else cached.verifiedAt,
                            entries = patched,
                        )
                        dirtyDirectories.remove(key)
                        return@synchronized patched
                    } catch (_: Exception) {
                        // A partial answer can propagate note deletions through
                        // sync. Pay for a full walk if the provider cannot patch.
                        uriCache.keys.removeAll { it.first == key }
                    }
                }
            }
            listingCache.remove(key)
            dirtyDirectories.remove(key)
            val parent = root(tree)
            require(isDirectory(parent)) { "Vault root is not a folder" }
            val full = mutableListOf<Map<String, Any?>>()
            listInto(tree, parent, "", true, full)
            val at = SystemClock.elapsedRealtime()
            listingCache[key] = CachedListing(at, at, full.toList())
            full
        }
        val parent = resolve(tree, path) ?: return emptyList()
        require(isDirectory(parent)) { "$path is not a folder" }
        val out = mutableListOf<Map<String, Any?>>()
        listInto(tree, parent, path, recursive, out)
        return out
    }

    private fun verifyListing(
        tree: Uri,
        entries: List<Map<String, Any?>>,
        dirty: MutableSet<String>,
    ) {
        val childrenByParent = entries.groupBy { (it["path"] as String).substringBeforeLast('/', "") }
        val parents = linkedSetOf("")
        entries.filter { it["isDirectory"] == true }.forEach {
            parents.add((it["path"] as String).substringBeforeLast('/', ""))
        }
        for (directory in parents) {
            val cached = childrenByParent[directory].orEmpty().associateBy { it["path"] }
            val fresh = mutableListOf<Map<String, Any?>>()
            listInto(tree, resolveRequired(tree, directory), directory, false, fresh)
            if (fresh.associateBy { it["path"] } != cached) dirty.add(directory)
            for (entry in fresh) {
                if (entry["isDirectory"] == true &&
                    entry["modified"] != cached[entry["path"]]?.get("modified")
                ) dirty.add(entry["path"] as String)
            }
        }
    }

    private fun patchListing(
        tree: Uri,
        entries: List<Map<String, Any?>>,
        dirty: Set<String>,
    ): List<Map<String, Any?>> {
        if (dirty.isEmpty()) return entries
        var patched = entries
        val pending = dirty.sortedBy { it.length }.toMutableSet()
        while (pending.isNotEmpty()) {
            val directory = pending.first()
            pending.remove(directory)
            val index = patched.indexOfFirst { it["path"] == directory && it["isDirectory"] == true }
            if (directory.isNotEmpty() && index < 0) {
                pending.add(directory.substringBeforeLast('/', ""))
                continue
            }
            val uri = resolve(tree, directory)
            val directoryEntry = try {
                uri?.let { metadata(it) }
            } catch (_: FileNotFoundException) {
                null
            }
            if (directoryEntry?.get("isDirectory") != true) {
                check(directory.isNotEmpty()) { "Vault root disappeared" }
                uriCache.remove(cacheKey(tree, directory))
                pending.add(directory.substringBeforeLast('/', ""))
                continue
            }
            val oldIndices = patched.withIndex().associate { (i, entry) -> entry["path"] to i }
            val children = mutableListOf<Map<String, Any?>>()
            listInto(tree, requireNotNull(uri), directory, false, children)
            val subtree = mutableListOf<Map<String, Any?>>()
            for (entry in children) {
                subtree.add(entry)
                if (entry["isDirectory"] == true) {
                    val childPath = entry["path"] as String
                    val oldIndex = oldIndices[childPath]
                    if (oldIndex != null && patched[oldIndex]["isDirectory"] == true) {
                        subtree.addAll(patched.subList(oldIndex + 1, patched.size).takeWhile {
                            (it["path"] as String).startsWith("$childPath/")
                        })
                    } else {
                        listInto(tree, resolveRequired(tree, childPath), childPath, true, subtree)
                        pending.removeAll { it == childPath || it.startsWith("$childPath/") }
                    }
                }
            }
            if (directory.isEmpty()) {
                patched = subtree
            } else {
                val end = index + 1 + patched.subList(index + 1, patched.size).takeWhile {
                    (it["path"] as String).startsWith("$directory/")
                }.size
                patched = patched.take(index) + (directoryEntry + ("path" to directory)) +
                    subtree + patched.drop(end)
            }
        }
        return patched
    }

    private fun listInto(
        tree: Uri,
        parent: Uri,
        prefix: String,
        recursive: Boolean,
        out: MutableList<Map<String, Any?>>,
    ) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree,
            DocumentsContract.getDocumentId(parent),
        )
        query(children).use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_SIZE)
            val modifiedColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
            while (cursor.moveToNext()) {
                val uri = DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(idColumn))
                val name = cursor.getString(nameColumn)
                val childPath = if (prefix.isEmpty()) name else "$prefix/$name"
                val directory = cursor.getString(mimeColumn) == DIRECTORY_MIME
                // Free cache warming: every scan starts with a recursive list,
                // so the reads that follow never re-enumerate a directory.
                uriCache[cacheKey(tree, childPath)] = uri
                out += mapOf(
                    "path" to childPath,
                    "isDirectory" to directory,
                    "size" to if (directory || cursor.isNull(sizeColumn)) null else cursor.getLong(sizeColumn),
                    "modified" to if (cursor.isNull(modifiedColumn)) null else cursor.getLong(modifiedColumn),
                )
                if (recursive && directory) listInto(tree, uri, childPath, true, out)
            }
        }
    }

    private fun metadata(uri: Uri): Map<String, Any?> {
        query(uri).use { cursor ->
            require(cursor.moveToFirst()) { "Document disappeared" }
            val mimeColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val directory = cursor.getString(mimeColumn) == DIRECTORY_MIME
            val sizeColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_SIZE)
            val modifiedColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
            return mapOf(
                "isDirectory" to directory,
                "size" to if (directory || cursor.isNull(sizeColumn)) null else cursor.getLong(sizeColumn),
                "modified" to if (cursor.isNull(modifiedColumn)) null else cursor.getLong(modifiedColumn),
            )
        }
    }

    private fun documentExists(uri: Uri): Boolean = try {
        query(uri).use { it.moveToFirst() }
    } catch (_: FileNotFoundException) {
        false
    }

    private fun query(uri: Uri): Cursor = resolver.query(
        uri,
        arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        ),
        null,
        null,
        null,
    ) ?: error("Storage provider returned no result")

    // Accepts a renamed document only if it really landed under [name].
    //
    // DocumentsContract.renameDocument does not fail when the name is taken —
    // AOSP's FileSystemProvider runs buildUniqueFile and silently returns
    // "name (1)" instead. Unchecked, that is not merely litter: in the replace
    // branch the original has already been renamed aside, and the caller goes
    // on to delete that backup, so the note's only good copy is deleted while
    // the new content sits under a name nothing will ever look up (child()
    // matches display names exactly).
    //
    // Observed on a real device as `.anthorum/vault (1).lock`. The process-wide
    // lock removes the in-process race that caused it; this catches the same
    // collision from any other writer on the tree, which no lock of ours can.
    private fun commit(tree: Uri, safe: String, name: String, committed: Uri) {
        val actual = runCatching { displayName(committed) }.getOrNull()
        if (actual != null && actual != name) {
            runCatching { DocumentsContract.deleteDocument(resolver, committed) }
            error("Storage provider renamed the document to \"$actual\"")
        }
        uriCache[cacheKey(tree, safe)] = committed
    }

    private fun displayName(uri: Uri): String {
        query(uri).use { cursor ->
            require(cursor.moveToFirst()) { "Folder disappeared" }
            return cursor.getString(
                cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            )
        }
    }

    private fun isDirectory(uri: Uri): Boolean {
        query(uri).use { cursor ->
            return cursor.moveToFirst() &&
                cursor.getString(cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)) == DIRECTORY_MIME
        }
    }

    // A new .nomedia stops future indexing, but the gallery keeps every image
    // it already indexed until the folder is scanned again.
    private fun forgetIndexedMedia(tree: Uri) = runCatching {
        val (volume, relative) = DocumentsContract.getTreeDocumentId(tree).split(":", limit = 2)
        val base = if (volume == "primary") {
            Environment.getExternalStorageDirectory().path
        } else {
            "/storage/$volume"
        }
        MediaScannerConnection.scanFile(context, arrayOf("$base/$relative"), null, null)
    }

    // Vault files reach ~200 MB (audio); a fixed cap would break reads that work today,
    // so only the out-of-memory case is turned into a clear error instead of a crash.
    private fun read(uri: Uri): ByteArray =
        try {
            resolver.openInputStream(uri)?.use { it.readBytes() } ?: error("Could not read document")
        } catch (e: OutOfMemoryError) {
            error("File is too large to read into memory")
        }

    private fun append(tree: Uri, path: String, bytes: ByteArray) {
        val safe = safePath(path)
        require(safe.isNotEmpty()) { "Cannot write the vault root" }
        val name = safe.substringAfterLast('/')
        val parent = ensureDirectory(tree, safe.substringBeforeLast('/', ""))
        val target = resolve(tree, safe) ?: DocumentsContract.createDocument(
            resolver, parent, "application/octet-stream", name,
        )?.also { commit(tree, safe, name, it) } ?: error("Could not create document")
        resolver.openOutputStream(target, "wa")?.use {
            it.write(bytes)
            it.flush()
        } ?: error("Could not append document")
    }

    private fun writeAtomic(tree: Uri, path: String, bytes: ByteArray) {
        val source = File.createTempFile("anthorum-write-", ".tmp", context.cacheDir)
        try {
            source.writeBytes(bytes)
            writeAtomic(tree, path, source)
        } finally {
            source.delete()
        }
    }

    // Visible for the instrumented test, which drives it against a
    // de-duplicating DocumentsProvider — the behaviour the Dart suite cannot
    // reproduce, because its "SAF" fake inherits POSIX rename.
    @androidx.annotation.VisibleForTesting
    internal fun writeAtomic(tree: Uri, path: String, source: File) {
        val safe = safePath(path)
        require(safe.isNotEmpty()) { "Cannot write the vault root" }
        val name = safe.substringAfterLast('/')
        val parentPath = safe.substringBeforeLast('/', "")
        val parent = ensureDirectory(tree, parentPath)
        val target = resolve(tree, safe)
        // Every write mints a new document id, so the old one is dead from
        // here on. Dropped up front: any failure below then just re-walks.
        invalidate(tree, safe)
        val temporaryName = ".$name.tylog-${System.nanoTime()}.tmp"
        val temporary = DocumentsContract.createDocument(
            resolver,
            parent,
            "application/octet-stream",
            temporaryName,
        ) ?: error("Could not create temporary document")
        try {
            resolver.openFileDescriptor(temporary, "wt")?.use { descriptor ->
                FileInputStream(source).use { input ->
                    FileOutputStream(descriptor.fileDescriptor).use { output ->
                        input.copyTo(output)
                        output.flush()
                        descriptor.fileDescriptor.sync()
                    }
                }
            } ?: error("Could not write temporary document")
            if (target == null) {
                val created = DocumentsContract.renameDocument(resolver, temporary, name)
                requireNotNull(created) { "Storage provider cannot rename documents safely" }
                commit(tree, safe, name, created)
                return
            }
            val backupName = ".$name.tylog-${System.nanoTime()}.backup"
            val backup = DocumentsContract.renameDocument(resolver, target, backupName)
                ?: error("Storage provider cannot replace documents safely")
            try {
                val committed = DocumentsContract.renameDocument(resolver, temporary, name)
                requireNotNull(committed) { "Storage provider could not commit document" }
                commit(tree, safe, name, committed)
                DocumentsContract.deleteDocument(resolver, backup)
            } catch (error: Throwable) {
                runCatching { DocumentsContract.renameDocument(resolver, backup, name) }
                throw error
            }
        } catch (error: Throwable) {
            runCatching { DocumentsContract.deleteDocument(resolver, temporary) }
            throw error
        }
    }

    private fun hash(uri: Uri): String {
        val digest = MessageDigest.getInstance("SHA-256")
        resolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        } ?: error("Could not hash document")
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun materialize(uri: Uri): File {
        val file = File.createTempFile("anthorum-materialized-", ".tmp", context.cacheDir)
        resolver.openInputStream(uri)?.use { input ->
            FileOutputStream(file).use(input::copyTo)
        } ?: error("Could not materialize document")
        return file
    }

}

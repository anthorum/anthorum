package org.anthorum.app

import android.os.Bundle
import android.util.Log
import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/**
 * What other apps shared, until the person answered it.
 *
 * Android may close the app in the background and give the intent that
 * started it again later. The shares not answered yet are kept in [file], so
 * they come back, and an answered one does not. After the person closed the
 * app there is no state to restore: the next start takes them from the file
 * with [takeOver]. Main thread only.
 */
class WaitingShares(private val file: () -> File) {
    private val queue = ArrayDeque<Map<String, String>>()

    /** The one the Dart side has; it asks for the next once this is answered. */
    private var inHand: Map<String, String>? = null

    /** Answered but not saved yet, by the Dart side's id: they come back after a restart. */
    private val unsaved = linkedMapOf<String, Map<String, String>>()

    /** The newest share, which Android gives again, while its files are copied. */
    private var copying: Any? = null

    /** What is copied of it already, by its place: it comes again with the rest. */
    private val copied = mutableMapOf<Int, Map<String, String>>()

    /** What came with the newest share: Android gives it again. */
    private val newest = mutableListOf<Map<String, String>>()

    /** Older shares whose files are still copied: Android gives only the newest again. */
    private val older = mutableSetOf<Any>()

    /** The files of the share being copied which the person answered before the app was closed. */
    var answered: Set<Int> = emptySet()
        private set

    /** The same, until the share is read again. */
    private var answeredBefore: Set<Int> = emptySet()

    /** Whether the files of an older share did not arrive before the app was closed. */
    var lost = false
        private set

    /** The files that wait: they stay, however old. */
    val files get() = (unsaved.values + listOfNotNull(inHand) + queue).mapNotNull { it["path"] }.map(::File)

    val size get() = unsaved.size + queue.size + if (inHand == null) 0 else 1

    private var closed = false
    private var lateFile: (() -> File)? = null

    /**
     * The activity is gone, and a newer one may have taken [file] over: it is
     * not written again. A share whose copy ends after this goes into a file of
     * its own from [late], or nowhere when Android gives the share again (null).
     */
    fun close(late: (() -> File)?) {
        closed = true
        lateFile = late
    }

    /** [copy]: what [copyStarted] gave for the share of which this is file [part]. */
    fun add(share: Map<String, String>, copy: Any? = null, part: Int = 0) {
        if (closed) {
            lateFile?.let { WaitingShares(it).add(share) }
            return
        }
        queue.add(share)
        // A recording is an intent of its own.
        if (share["action"] != null) newest.clear() else if (copy === copying) newest.add(share)
        if (copy != null && copy === copying) copied[part] = share
        // The app can end before Android asks for the state, or without asking.
        write()
    }

    fun next(): Map<String, String>? {
        val answered = inHand != null
        inHand = queue.removeFirstOrNull()
        if (answered) write()
        return inHand
    }

    /** The share in hand could not be saved yet. */
    fun keep(id: String) {
        inHand?.let { unsaved[id] = it }
        inHand = null
        write()
    }

    /** The share kept as [id] is in the vault now. */
    fun saved(id: String) {
        unsaved.remove(id)
        write()
    }

    /** What is not answered yet. A recording never starts by itself later. */
    private fun waiting() = (unsaved.values + listOfNotNull(inHand) + queue).filter { it["action"] == null }

    /** Of a share whose files are still copied: Android may give it again. */
    private fun half(share: Map<String, String>) = copied.values.any { it === share }

    private fun text() = JSONArray(waiting().map { share ->
        JSONObject(share).apply { if (half(share)) put(HALF, "yes") }
    }).toString()

    /** Whole or not at all: what an earlier time left stays until then. */
    private fun write(text: String = text()): Boolean {
        if (closed) return false
        try {
            val target = file()
            target.parentFile?.mkdirs()
            val fresh = File(target.path + ".new")
            fresh.writeText(text)
            if (fresh.renameTo(target)) return true
            fresh.delete()
            Log.w("Anthorum", "Could not keep a share")
        } catch (error: Exception) {
            Log.w("Anthorum", "Could not keep a share", error)
        }
        return false
    }

    private fun read(text: String, half: Boolean): List<Map<String, String>> {
        val shares = JSONArray(text)
        return (0 until shares.length()).map(shares::getJSONObject)
            .filter { half || !it.has(HALF) }
            .map { share -> (share.keys().asSequence().toSet() - HALF).associateWith { share.getString(it) } }
    }

    /**
     * Takes the shares in [files], left by times the app was closed for good.
     * Such a file stays for a while, empty: Android may still start that time again.
     */
    fun takeOver(files: List<File>) {
        for (left in files) {
            try {
                val text = left.readText()
                val shares = read(text, half = true)
                if (shares.isEmpty()) {
                    if (left.lastModified() < System.currentTimeMillis() - MONTH) left.delete()
                    continue
                }
                queue.addAll(shares)
                if (write()) left.writeText(NONE)
            } catch (error: Exception) {
                Log.w("Anthorum", "Could not read a kept share", error)
            }
        }
    }

    /** A new share came. Null without [files]: its text is here already. */
    fun copyStarted(files: Boolean = true): Any? {
        copying?.let { older.add(it) }
        copied.clear()
        newest.clear()
        // Only the first one after a restart is a share that is read again.
        answered = if (files) answeredBefore else emptySet()
        answeredBefore = emptySet()
        copying = if (files) Any() else null
        return copying
    }

    fun copyEnded(copy: Any?) {
        if (copy == null) return
        older.remove(copy)
        if (copy !== copying) return
        copying = null
        copied.clear()
        answered = emptySet()
    }

    fun save(state: Bundle) {
        // Half copied: its files are asked for again.
        var again = copying != null
        var gone = older.isNotEmpty()
        val open = unsaved.values + listOfNotNull(inHand) + queue
        val done = answeredBefore + answered + copied.filterValues { share -> open.none { it === share } }.keys
        // Not in the state itself: a long text is too much for it.
        val text = text()
        if (!write(text)) {
            // What an earlier time left would come back instead.
            try { file().delete() } catch (_: Exception) {}
            if (text.length < SMALL) {
                state.putString(KEPT, text)
            } else {
                again = true
                gone = true
            }
        }
        state.putBoolean(AGAIN, again)
        state.putBoolean(OLDER, waiting().any { share -> !half(share) && newest.none { it === share } })
        state.putBoolean(LOST, gone)
        state.putIntegerArrayList(DONE, ArrayList(done))
    }

    /** Takes back what [save] kept. True when the intent has to be read again. */
    fun restore(state: Bundle): Boolean {
        val again = state.getBoolean(AGAIN)
        lost = state.getBoolean(LOST)
        answeredBefore = state.getIntegerArrayList(DONE)?.toSet() ?: emptySet()
        try {
            queue.addAll(read(state.getString(KEPT) ?: file().readText(), half = !again))
        } catch (error: Exception) {
            Log.w("Anthorum", "Could not read a kept share", error)
            // Asked once more rather than lost; Android gives only the newest.
            if (state.getBoolean(OLDER)) lost = true
            return true
        }
        return again
    }

    private companion object {
        const val AGAIN = "readShareAgain"
        const val OLDER = "olderSharesWaiting"
        const val LOST = "shareLost"
        const val DONE = "shareFilesAnswered"
        const val KEPT = "sharesKept"
        const val HALF = "halfCopied"
        const val NONE = "[]"
        const val MONTH = 30 * 24 * 60 * 60 * 1000L

        /** What a state can hold: Android refuses one of about a megabyte. */
        const val SMALL = 100_000
    }
}

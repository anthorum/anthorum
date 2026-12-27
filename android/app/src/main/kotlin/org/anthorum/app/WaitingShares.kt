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
 * they come back, and an answered one does not. Main thread only.
 */
class WaitingShares(private val file: () -> File) {
    private val queue = ArrayDeque<Map<String, String>>()

    /** The one the Dart side has; it asks for the next once this is answered. */
    private var inHand: Map<String, String>? = null

    /** Answered, but their files are not in the vault yet: asked again after a restart. */
    private val unsaved = mutableListOf<Map<String, String>>()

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
    val files get() = (unsaved + listOfNotNull(inHand) + queue).mapNotNull { it["path"] }.map(::File)

    val size get() = unsaved.size + queue.size + if (inHand == null) 0 else 1

    /** [copy]: what [copyStarted] gave for the share of which this is file [part]. */
    fun add(share: Map<String, String>, copy: Any? = null, part: Int = 0) {
        queue.add(share)
        // A recording is an intent of its own.
        if (share["action"] != null) newest.clear() else if (copy === copying) newest.add(share)
        if (copy != null && copy === copying) copied[part] = share
    }

    fun next(): Map<String, String>? {
        inHand = queue.removeFirstOrNull()
        return inHand
    }

    /** The file of the share in hand could not be saved yet. */
    fun keep() {
        inHand?.let { unsaved.add(it) }
        inHand = null
    }

    /** The kept share with the file [path] is in the vault now. */
    fun saved(path: String) {
        unsaved.removeAll { it["path"] == path }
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
        val open = unsaved + listOfNotNull(inHand) + queue
        // A recording never starts by itself later.
        val waiting = open.filter { share ->
            share["action"] == null && copied.values.none { it === share }
        }
        val done = answeredBefore + answered + copied.filterValues { share -> open.none { it === share } }.keys
        val text = JSONArray(waiting.map { JSONObject(it) }).toString()
        try {
            // Not in the state itself: a long text is too much for it.
            val target = file()
            target.parentFile?.mkdirs()
            target.writeText(text)
        } catch (error: Exception) {
            Log.w("Anthorum", "Could not keep a share", error)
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
        state.putBoolean(OLDER, waiting.any { share -> newest.none { it === share } })
        state.putBoolean(LOST, gone)
        state.putIntegerArrayList(DONE, ArrayList(done))
    }

    /** Takes back what [save] kept. True when the intent has to be read again. */
    fun restore(state: Bundle): Boolean {
        val again = state.getBoolean(AGAIN)
        lost = state.getBoolean(LOST)
        answeredBefore = state.getIntegerArrayList(DONE)?.toSet() ?: emptySet()
        try {
            val waiting = JSONArray(state.getString(KEPT) ?: file().readText())
            for (i in 0 until waiting.length()) {
                val share = waiting.getJSONObject(i)
                queue.add(share.keys().asSequence().associateWith { share.getString(it) })
            }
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

        /** What a state can hold: Android refuses one of about a megabyte. */
        const val SMALL = 100_000
    }
}

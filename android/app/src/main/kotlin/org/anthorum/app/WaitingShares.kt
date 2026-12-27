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

    /** The newest share, which Android gives again, while its files are copied. */
    private var copying: Any? = null

    /** What is copied of it already: it comes again with the rest. */
    private val copied = mutableListOf<Map<String, String>>()

    val size get() = queue.size + if (inHand == null) 0 else 1

    /** [copy]: what [copyStarted] gave for the share that this is a part of. */
    fun add(share: Map<String, String>, copy: Any? = null) {
        queue.add(share)
        if (copy != null && copy === copying) copied.add(share)
    }

    fun next(): Map<String, String>? {
        inHand = queue.removeFirstOrNull()
        return inHand
    }

    /** A new share came. Null without [files]: its text is here already. */
    fun copyStarted(files: Boolean = true): Any? {
        copied.clear()
        copying = if (files) Any() else null
        return copying
    }

    fun copyEnded(copy: Any?) {
        if (copy == null || copy !== copying) return
        copying = null
        copied.clear()
    }

    fun save(state: Bundle) {
        // Half copied: its files are asked for again.
        var again = copying != null
        // A recording never starts by itself later.
        val waiting = (listOfNotNull(inHand) + queue).filter { share ->
            share["action"] == null && copied.none { it === share }
        }
        try {
            // Not in the state itself: a long text is too much for it.
            val target = file()
            target.parentFile?.mkdirs()
            target.writeText(JSONArray(waiting.map { JSONObject(it) }).toString())
        } catch (error: Exception) {
            Log.w("Anthorum", "Could not keep a share", error)
            // What an earlier time left would come back instead.
            try { file().delete() } catch (_: Exception) {}
            again = again || waiting.isNotEmpty()
        }
        state.putBoolean(AGAIN, again)
    }

    /** Takes back what [save] kept. True when the intent has to be read again. */
    fun restore(state: Bundle): Boolean {
        val again = state.getBoolean(AGAIN)
        try {
            val waiting = JSONArray(file().readText())
            for (i in 0 until waiting.length()) {
                val share = waiting.getJSONObject(i)
                add(share.keys().asSequence().associateWith { share.getString(it) })
            }
        } catch (error: Exception) {
            Log.w("Anthorum", "Could not read a kept share", error)
            // Asked once more rather than lost.
            return true
        }
        return again
    }

    private companion object {
        const val AGAIN = "readShareAgain"
    }
}

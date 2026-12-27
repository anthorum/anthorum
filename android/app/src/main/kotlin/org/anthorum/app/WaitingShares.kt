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

    /** Shares whose files are being copied. */
    private var copying = 0

    val size get() = queue.size + if (inHand == null) 0 else 1

    fun add(share: Map<String, String>) {
        queue.add(share)
    }

    fun next(): Map<String, String>? {
        inHand = queue.removeFirstOrNull()
        return inHand
    }

    fun copyStarted() {
        copying++
    }

    fun copyEnded() {
        copying--
    }

    fun save(state: Bundle) {
        // Half copied: its files are asked for again.
        var again = copying > 0
        // A recording never starts by itself later.
        val waiting = (listOfNotNull(inHand) + queue).filter { it["action"] == null }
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

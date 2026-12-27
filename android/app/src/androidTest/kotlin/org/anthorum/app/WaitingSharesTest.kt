package org.anthorum.app

import android.os.Bundle
import androidx.test.InstrumentationRegistry
import androidx.test.runner.AndroidJUnit4
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** What comes back when Android closed the app and starts it again. */
@RunWith(AndroidJUnit4::class)
class WaitingSharesTest {
    private val file = File(InstrumentationRegistry.getTargetContext().cacheDir, "test_shares.json")
    private val one = mapOf("text" to "One \"quoted\"\nline", "title" to "T")
    private val two = mapOf("path" to "/tmp/two.png", "mime" to "image/png")

    private fun shares() = WaitingShares { file }

    /** [before] as the app finds it after the restart. */
    private fun restarted(before: WaitingShares): WaitingShares {
        val state = Bundle()
        before.save(state)
        return shares().also { assertFalse(it.restore(state)) }
    }

    @After
    fun deleteFile() {
        file.deleteRecursively()
    }

    @Test
    fun aShareWithoutAnAnswerComesBack() {
        val before = shares()
        before.add(one)
        before.add(two)
        assertEquals(one, before.next())
        val after = restarted(before)
        assertEquals(2, after.size)
        assertEquals(one, after.next())
        assertEquals(two, after.next())
    }

    @Test
    fun anAnsweredShareDoesNotComeBack() {
        val before = shares()
        before.add(one)
        before.add(two)
        before.next()
        // Asked for the next: the first is answered.
        before.next()
        assertEquals(two, restarted(before).next())
        assertNull(before.next())
        assertEquals(0, restarted(before).size)
    }

    @Test
    fun aLongTextComesBackWhole() {
        val before = shares()
        val long = mapOf("text" to "x".repeat(2_000_000))
        before.add(long)
        assertEquals(long, restarted(before).next())
    }

    @Test
    fun aRecordingDoesNotStartByItself() {
        val before = shares()
        before.add(mapOf("action" to "record"))
        assertEquals(0, restarted(before).size)
    }

    @Test
    fun aWaitingShareStaysWhileAnotherIsCopied() {
        val before = shares()
        before.add(one)
        before.copyStarted()
        val state = Bundle()
        before.save(state)
        val after = shares()
        assertTrue(after.restore(state))
        assertEquals(one, after.next())
    }

    @Test
    fun aFileOfAHalfCopiedShareComesOnce() {
        val before = shares()
        before.add(one)
        val copy = before.copyStarted()
        before.add(two, copy)
        val state = Bundle()
        before.save(state)
        val after = shares()
        // Read again, with the files that were copied before.
        assertTrue(after.restore(state))
        assertEquals(one, after.next())
        assertNull(after.next())
        before.copyEnded(copy)
        assertEquals(2, restarted(before).size)
    }

    @Test
    fun aTextIsNotAskedForAgain() {
        val before = shares()
        // Files of an older share are still copied: Android gives the text again.
        before.copyStarted()
        before.add(one, before.copyStarted(files = false))
        assertEquals(one, restarted(before).next())
    }

    @Test
    fun aShareWhoseFileIsGoneIsReadAgain() {
        val before = shares()
        before.add(one)
        val state = Bundle()
        before.save(state)
        file.delete()
        assertTrue(shares().restore(state))
    }

    @Test
    fun aHalfCopiedOrUnkeptShareIsReadAgain() {
        val copying = shares()
        copying.copyStarted()
        val state = Bundle()
        copying.save(state)
        assertTrue(shares().restore(state))
        // A folder where the file should be: it can't be written.
        file.delete()
        File(file, "x").mkdirs()
        val full = shares()
        full.add(one)
        full.save(state)
        assertTrue(shares().restore(state))
    }
}

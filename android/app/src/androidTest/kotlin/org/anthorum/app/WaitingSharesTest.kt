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
        next.delete()
        late.delete()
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
    fun aShareThatWasNotSavedComesBack() {
        val before = shares()
        before.add(two)
        before.add(one)
        assertEquals(two, before.next())
        before.keep("a")
        // The next one is answered as usual.
        assertEquals(one, before.next())
        assertNull(before.next())
        assertEquals(listOf(File("/tmp/two.png")), before.files)
        assertEquals(two, restarted(before).next())
        before.saved("a")
        assertEquals(0, restarted(before).size)
    }

    private val late = File(file.path + "-late")
    private val next = File(file.path + "-next")

    /** A start after the person closed the app: no state, a file of its own. */
    private fun startedAnew() = WaitingShares { next }.also { it.takeOver(listOf(file)) }

    @Test
    fun aKeptShareComesBackAfterThePersonClosedTheApp() {
        val before = shares()
        before.add(one)
        before.add(two)
        before.next()
        before.keep("a")
        val after = startedAnew()
        assertEquals(one, after.next())
        assertEquals(two, after.next())
        // Taken once: another start has it from the new file only.
        assertEquals(0, shares().also { it.takeOver(listOf(file)) }.size)
        assertEquals(1, shares().also { it.takeOver(listOf(next)) }.size)
    }

    @Test
    fun aShareThatJustArrivedComesBackAfterTheAppEndedAtOnce() {
        val before = shares()
        before.add(one)
        assertEquals(one, startedAnew().next())
        val copying = shares()
        copying.add(two, copying.copyStarted())
        copying.next()
        assertEquals(two, shares().also { it.takeOver(listOf(file)) }.next())
    }

    @Test
    fun aCopyThatEndsAfterTheActivityLeavesTheTakenSharesAlone() {
        val before = shares()
        before.add(one)
        val copy = before.copyStarted()
        before.close { late }
        assertEquals(one, startedAnew().next())
        before.add(two, copy)
        // Only the late one is new, in a file of its own.
        assertEquals(0, shares().also { it.takeOver(listOf(file)) }.size)
        val after = shares().also { it.takeOver(listOf(late)) }
        assertEquals(two, after.next())
        assertNull(after.next())
    }

    @Test
    fun aCopyThatAndroidAsksForAgainIsNotKeptTwice() {
        val before = shares()
        val copy = before.copyStarted()
        before.save(Bundle())
        before.close(null)
        before.add(two, copy)
        assertEquals(0, startedAnew().size)
    }

    @Test
    fun aSavedOrAnsweredShareDoesNotComeBackAfterThePersonClosedTheApp() {
        val before = shares()
        before.add(one)
        before.next()
        before.keep("a")
        before.saved("a")
        assertEquals(0, startedAnew().size)
        before.add(two)
        before.save(Bundle())
        before.next()
        before.next()
        assertEquals(0, startedAnew().size)
    }

    @Test
    fun aFileOfAHalfCopiedShareComesBackAfterThePersonClosedTheApp() {
        val before = shares()
        before.add(two, before.copyStarted())
        before.next()
        before.keep("a")
        before.save(Bundle())
        assertEquals(two, startedAnew().next())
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
        assertFalse(shares().also { it.restore(state) }.lost)
        before.copyStarted(files = false)
        before.add(two)
        before.save(state)
        file.delete()
        // Only the newest comes again.
        assertTrue(shares().also { it.restore(state) }.lost)
    }

    @Test
    fun anOlderShareStillCopiedIsToldAsLost() {
        val before = shares()
        val copy = before.copyStarted()
        before.add(one, before.copyStarted(files = false))
        val state = Bundle()
        before.save(state)
        assertTrue(shares().also { it.restore(state) }.lost)
        before.copyEnded(copy)
        val later = Bundle()
        before.save(later)
        assertFalse(shares().also { it.restore(later) }.lost)
    }

    @Test
    fun anAnsweredFileOfAHalfCopiedShareIsNotCopiedAgain() {
        val before = shares()
        val copy = before.copyStarted()
        before.add(one, copy, 0)
        before.add(two, copy, 1)
        before.next()
        before.next()
        val state = Bundle()
        before.save(state)
        val after = shares()
        assertTrue(after.restore(state))
        val again = after.copyStarted()
        assertEquals(setOf(0), after.answered)
        // Closed a second time while the rest is copied.
        after.save(state)
        val third = shares()
        assertTrue(third.restore(state))
        third.copyStarted()
        assertEquals(setOf(0), third.answered)
        // A new share has its own files.
        after.copyEnded(again)
        after.copyStarted()
        assertEquals(emptySet<Int>(), after.answered)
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
        assertEquals(one, shares().also { assertFalse(it.restore(state)) }.next())
        full.add(mapOf("text" to "x".repeat(200_000)))
        full.save(state)
        assertTrue(shares().restore(state))
    }
}

package org.anthorum.app

import androidx.test.runner.AndroidJUnit4
import java.io.ByteArrayOutputStream
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** What of a trace goes into a report: code only, never names of files or memory. */
@RunWith(AndroidJUnit4::class)
class ExitReportsTest {
    /** Android lists the newest first; the app wants it last. */
    @Test
    fun ofManyEndsTheNewestStay() {
        assertEquals(
            listOf(3L, 4L, 5L, 6L, 7L),
            ExitReports.newest(listOf(7L, 6L, 5L, 4L, 3L, 2L, 1L)) { it },
        )
    }

    @Test
    fun anAnrKeepsOnlyTheFramesOfTheMainThread() {
        val trace = """
            Abort message: 'secret abort message'
            Cmd line: org.example.app

            "worker" prio=5 tid=9 Native
              at org.example.Other.run(Other.java:3)

            "main" prio=5 tid=1 Blocked
              | group="main" sCount=1
              native: #00 pc 000000000009ac38  /apex/example/lib64/libc.so (syscall+24) (BuildId: 0a1b)
              native: #01 pc 0000000000001000  /data/user/0/example/secret-diary.typ
              at org.example.Reader.read(Reader.java:42)
              - waiting to lock <0x0a> (a java.lang.Object) held by thread 9
              at android.os.MessageQueue.nativePollOnce(Native method)
              memory near x0: 73656372657420

            "after" prio=5 tid=10 Native
              at org.example.After.run(After.java:1)
        """.trimIndent()
        assertEquals(
            listOf(
                "native: libc.so +0x9ac38 syscall+24",
                "native: ? +0x1000",
                "at org.example.Reader.read(Reader.java:42)",
                "at android.os.MessageQueue.nativePollOnce(Native method)",
            ),
            ExitReports.anrFrames(trace.lineSequence()),
        )
    }

    @Test
    fun aTombstoneKeepsTheSignalAndTheCrashingThread() {
        val frame = message {
            number(1, 0x1a2bc)
            number(2, 0x7000000000)
            text(4, "read_page")
            text(6, "/data/app/example/lib/arm64/libexample.so")
            text(8, "0a1b2c")
        }
        fun thread(id: Long, backtrace: ByteArray) = message {
            number(1, id)
            bytes(2, message {
                number(1, id)
                text(2, "secret-diary.typ")
                bytes(4, backtrace)
                bytes(5, message { text(3, "secret memory dump") })
            })
        }
        val tombstone = message {
            number(5, 100)
            number(6, 101)
            text(9, "secret command line")
            bytes(10, message {
                number(1, 11)
                text(2, "SIGSEGV")
                number(3, 1)
                text(4, "SEGV_MAPERR")
            })
            text(14, "secret abort message")
            bytes(16, thread(102, message { text(4, "other_thread") }))
            bytes(16, thread(101, frame))
            bytes(19, message { text(2, "/data/user/0/example/secret-diary.typ") })
        }
        assertEquals(
            listOf("SIGSEGV SEGV_MAPERR", "libexample.so +0x1a2bc read_page 0a1b2c"),
            ExitReports.tombstoneFrames(tombstone),
        )
    }

    private class Message {
        val out = ByteArrayOutputStream()

        private fun varint(value: Long) {
            var rest = value
            while (rest and 0x7f.toLong().inv() != 0L) {
                out.write((rest.toInt() and 0x7f) or 0x80)
                rest = rest ushr 7
            }
            out.write(rest.toInt())
        }

        fun number(field: Int, value: Long) {
            varint((field.toLong() shl 3))
            varint(value)
        }

        fun bytes(field: Int, value: ByteArray) {
            varint((field.toLong() shl 3) or 2)
            varint(value.size.toLong())
            out.write(value)
        }

        fun text(field: Int, value: String) = bytes(field, value.toByteArray())
    }

    private fun message(fill: Message.() -> Unit): ByteArray =
        Message().apply(fill).out.toByteArray()
}

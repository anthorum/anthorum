// Feature: vaults
package org.anthorum.app

import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.Executors

/// How the app ended before, for the error reports of a test version (GP.2).
/// Channel `org.anthorum.app/exits`: `exits` {since} -> list of maps, `space` -> map.
/// Only what is picked here leaves: never a description or a raw trace.
class ExitReports(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.anthorum.app/exits")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "exits" -> {
                    val since = (call.arguments as? Map<*, *>)?.get("since") as? Number
                    answer(result, emptyList<Any>()) {
                        if (since == null || Build.VERSION.SDK_INT < 30) emptyList<Any>()
                        else exits(since.toLong())
                    }
                }
                "space" -> answer(result, emptyMap<String, Any>()) { space() }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private fun answer(result: MethodChannel.Result, empty: Any, read: () -> Any) {
        worker.execute {
            // Throwable: a large trace can also run out of memory.
            val value = try { read() } catch (e: Throwable) { empty }
            main.post { result.success(value) }
        }
    }

    private fun space(): Map<String, Any> {
        val disk = StatFs(context.filesDir.path)
        val activity = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return mapOf(
            "free" to disk.availableBytes,
            "total" to disk.totalBytes,
            "lowRam" to activity.isLowRamDevice,
            "model" to Build.MODEL,
            "maker" to Build.MANUFACTURER,
            "sdk" to Build.VERSION.SDK_INT,
        )
    }

    /// The newest [MAX_EXITS] after [since], the newest last: the app asks for
    /// each time only once, and gives the last run's trail to the last one.
    @RequiresApi(30)
    private fun exits(since: Long): List<Map<String, Any>> {
        val activity = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val ends = activity.getHistoricalProcessExitReasons(context.packageName, 0, 0)
            .filter {
                it.timestamp > since && it.processName == context.applicationInfo.processName &&
                    reasonName(it.reason) != null
            }
        return newest(ends) { it.timestamp }
            .map {
                mapOf(
                    "at" to it.timestamp,
                    "reason" to reasonName(it.reason)!!,
                    "foreground" to
                        (it.importance <= RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE),
                    "pssKb" to it.pss,
                    "rssKb" to it.rss,
                    "status" to it.status,
                    "frames" to frames(it),
                )
            }
    }

    @RequiresApi(30)
    private fun reasonName(reason: Int): String? = when (reason) {
        ApplicationExitInfo.REASON_CRASH -> "crash"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash_native"
        ApplicationExitInfo.REASON_ANR -> "anr"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "low_memory"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "resources"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "init"
        else -> null
    }

    /// A trace that cannot be read leaves the exit without frames.
    @RequiresApi(30)
    private fun frames(exit: ApplicationExitInfo): List<String> = try {
        val anr = exit.reason == ApplicationExitInfo.REASON_ANR
        // The tombstone of a native crash is there from Android 12.
        val native = Build.VERSION.SDK_INT >= 31 &&
            exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE
        if (!anr && !native) emptyList()
        else exit.traceInputStream?.use { trace ->
            if (anr) trace.bufferedReader().useLines { anrFrames(it) }
            else tombstoneFrames(readLimited(trace))
        } ?: emptyList()
    } catch (e: Throwable) {
        emptyList()
    }

    private fun readLimited(input: InputStream): ByteArray {
        val bytes = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return bytes.toByteArray()
            check(bytes.size() + count <= MAX_TOMBSTONE) { "Tombstone too large" }
            bytes.write(buffer, 0, count)
        }
    }

    companion object {
        private const val MAX_EXITS = 5
        private const val MAX_FRAMES = 60
        private const val MAX_TOMBSTONE = 32 * 1024 * 1024

        private val JAVA_LINE = Regex("""^\s+at ([\w$.<>-]+)\(([^()]*)\)""")
        private val SOURCE = Regex("""Native method|Unknown Source|[\w$.-]+(:\d+)?""")
        private val NATIVE_LINE = Regex("""^\s+native: #\d+ pc ([0-9a-fA-F]+)\s+(.+)$""")
        private val NOTE = Regex(""" \((?:offset [^()]*|BuildId: [^()]*|deleted)\)""")
        private val FUNCTION = Regex("""^\((.+)\)$""")
        private val CODE_FILE =
            Regex("""[\w+.!=@-]*\.(so|apk|oat|odex|vdex|jar|dex|art)|app_process(32|64)?|linker(64)?""")
        private val HEX = Regex("[0-9a-fA-F]+")
        private val SIGNAL = Regex("[A-Z0-9_?]+")

        internal fun <T> newest(ends: List<T>, at: (T) -> Long): List<T> =
            ends.sortedBy(at).takeLast(MAX_EXITS)

        /// The stack of the thread "main" in an ANR trace, rebuilt from its parts.
        internal fun anrFrames(lines: Sequence<String>): List<String> = lines
            .dropWhile { !it.startsWith("\"main\" ") }
            .drop(1)
            .takeWhile { it.isNotBlank() && !it.startsWith("\"") }
            .mapNotNull(::anrFrame)
            .take(MAX_FRAMES)
            .toList()

        private fun anrFrame(line: String): String? {
            JAVA_LINE.find(line)?.let { match ->
                val (method, source) = match.destructured
                return "at $method(${source.takeIf { SOURCE.matches(it) }.orEmpty()})"
            }
            val (pc, rest) = NATIVE_LINE.find(line)?.destructured ?: return null
            val plain = rest.replace(NOTE, "")
            val symbol = FUNCTION.find(plain.substringAfter(' ', "").trim())?.groupValues?.get(1)
            return listOfNotNull(
                "native:", library(plain.substringBefore(' ')), "+0x${pc.trimStart('0')}",
                symbol?.let(::function),
            ).joinToString(" ")
        }

        /// The base name of a file with code in it; any other name stays here.
        private fun library(path: String): String =
            path.substringAfterLast('/').takeIf { CODE_FILE.matches(it) } ?: "?"

        private fun function(name: String): String? =
            name.takeIf { it.isNotEmpty() && '/' !in it && '\n' !in it }?.take(300)

        // Field numbers of system/core/debuggerd/proto/tombstone.proto:
        // Tombstone tid=6, signal_info=10, threads=16 (map: key=1, value=2);
        // Signal name=2, code_name=4; Thread current_backtrace=4;
        // BacktraceFrame rel_pc=1, function_name=4, file_name=6, build_id=8.

        /// The signal and the crashing thread's backtrace of a tombstone. All
        /// other fields are skipped unread.
        internal fun tombstoneFrames(bytes: ByteArray): List<String> {
            var tid = 0L
            var signal: Proto? = null
            val threads = mutableListOf<Proto>()
            Proto(bytes).each { field ->
                when (field) {
                    6 -> tid = number()
                    10 -> signal = message()
                    16 -> threads.add(message())
                    else -> skip()
                }
            }
            val frames = mutableListOf<String>()
            signal?.let { info ->
                var name = ""
                var code = ""
                info.each { field ->
                    when (field) {
                        2 -> name = text()
                        4 -> code = text()
                        else -> skip()
                    }
                }
                listOf(name, code).filter { SIGNAL.matches(it) }.joinToString(" ")
                    .takeIf { it.isNotEmpty() }?.let { frames.add(it) }
            }
            for (entry in threads) {
                var key = 0L
                var thread: Proto? = null
                entry.each { field ->
                    when (field) {
                        1 -> key = number()
                        2 -> thread = message()
                        else -> skip()
                    }
                }
                if (key != tid) continue
                thread?.each { field ->
                    if (field == 4 && frames.size < MAX_FRAMES) frames.add(backtraceFrame(message()))
                    else skip()
                }
            }
            return frames
        }

        private fun backtraceFrame(frame: Proto): String {
            var pc = 0L
            var name = ""
            var file = ""
            var build = ""
            frame.each { field ->
                when (field) {
                    1 -> pc = number()
                    4 -> name = text()
                    6 -> file = text()
                    8 -> build = text()
                    else -> skip()
                }
            }
            return listOfNotNull(
                library(file.removeSuffix(" (deleted)")),
                "+0x${java.lang.Long.toHexString(pc)}",
                function(name),
                build.takeIf { HEX.matches(it) },
            ).joinToString(" ")
        }
    }

    /// One protobuf message in the wire format, a part of [bytes]. A broken one
    /// throws.
    private class Proto(
        private val bytes: ByteArray,
        private var at: Int = 0,
        private val end: Int = bytes.size,
    ) {
        private var wire = 0

        /// Calls [read] once for each field; it must take the value or skip it.
        fun each(read: Proto.(field: Int) -> Unit) {
            while (at < end) {
                val tag = varint()
                wire = (tag and 7).toInt()
                read((tag ushr 3).toInt())
            }
        }

        fun number(): Long {
            require(wire == 0)
            return varint()
        }

        fun message(): Proto {
            require(wire == 2)
            val start = advance(varint())
            return Proto(bytes, start, at)
        }

        fun text(): String {
            require(wire == 2)
            val start = advance(varint())
            return String(bytes, start, at - start, Charsets.UTF_8)
        }

        fun skip() {
            when (wire) {
                0 -> varint()
                1 -> advance(8)
                2 -> advance(varint())
                5 -> advance(4)
                else -> throw IllegalStateException("Unknown wire type")
            }
        }

        private fun advance(count: Long): Int {
            require(count >= 0 && count <= end - at)
            val start = at
            at += count.toInt()
            return start
        }

        private fun varint(): Long {
            var value = 0L
            var shift = 0
            while (true) {
                require(at < end && shift < 64)
                val byte = bytes[at++].toInt()
                value = value or ((byte and 0x7f).toLong() shl shift)
                if (byte and 0x80 == 0) return value
                shift += 7
            }
        }
    }
}

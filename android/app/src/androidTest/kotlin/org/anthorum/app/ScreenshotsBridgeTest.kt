package org.anthorum.app

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.test.InstrumentationRegistry
import androidx.test.runner.AndroidJUnit4
import io.flutter.plugin.common.BinaryMessenger
import java.nio.ByteBuffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Reads a long list of new screenshots in parts, as `sendNewScreenshots` does.
 * The pictures are made up, in a folder of their own, and deleted afterwards.
 */
@RunWith(AndroidJUnit4::class)
class ScreenshotsBridgeTest {
    private val context = InstrumentationRegistry.getTargetContext()
    private val made = mutableListOf<Uri>()

    private class SilentMessenger : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?) {}
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}
        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}
    }

    @After
    fun deletePictures() {
        for (uri in made) context.contentResolver.delete(uri, null, null)
    }

    @Test
    fun everyPictureOfALongListArrivesOnce() {
        assumeTrue(Build.VERSION.SDK_INT >= 29)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.uiAutomation.grantRuntimePermission(
            context.packageName,
            if (Build.VERSION.SDK_INT >= 33) android.Manifest.permission.READ_MEDIA_IMAGES
            else android.Manifest.permission.READ_EXTERNAL_STORAGE,
        )
        // On screen, or some phones freeze the app halfway.
        val activity = instrumentation.startActivitySync(
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        val start = System.currentTimeMillis() - 1000
        val names = (1..310).map { "made-up-$it.png" }
        for (name in names) {
            val uri = context.contentResolver.insert(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, name)
                    put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                    put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/AnthorumTest-Screenshots")
                },
            )!!
            made.add(uri)
            context.contentResolver.openOutputStream(uri)!!.use { it.write(ByteArray(200 * 1024)) }
        }

        lateinit var bridge: ScreenshotsBridge
        instrumentation.runOnMainSync {
            bridge = ScreenshotsBridge(context, SilentMessenger(), activity)
        }
        val seen = mutableListOf<String>()
        var since = start
        var after = 0L
        while (true) {
            val part = bridge.newScreenshots(since, after, 20)
            if (part.isEmpty()) break
            assertTrue(part.sumOf { (it["bytes"] as ByteArray).size.toLong() } <= ScreenshotsBridge.MAX_REPLY_BYTES)
            seen += part.map { it["name"] as String }.filter { it in names }
            since = part.last()["added"] as Long
            after = part.last()["id"] as Long
        }
        bridge.dispose()
        assertEquals(names.sorted(), seen.sorted())
    }
}

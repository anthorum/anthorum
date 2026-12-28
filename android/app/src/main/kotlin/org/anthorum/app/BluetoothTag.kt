package org.anthorum.app

import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/// How paired phones know each other on the radio without calling out who they
/// are: a mark made of the device's id and the time, new every quarter of an
/// hour. Only a paired device knows the id and can tell whose mark it is; for
/// anyone else it is noise. It opens nothing: the tunnel checks the device
/// itself.
internal object BluetoothTag {
    const val SIZE = 8
    private const val SLOT = 15 * 60 * 1000L

    /// Clocks of phones that were long without internet may differ so much.
    private const val SLOTS_APART = 4L

    fun slot(millis: Long): Long = millis / SLOT

    fun of(id: String, slot: Long): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(id.toByteArray(), "HmacSHA256"))
        return mac.doFinal("anthorum-bluetooth-$slot".toByteArray()).copyOf(SIZE)
    }

    /// Which of [ids] has [tag] around [slot].
    fun owner(tag: ByteArray, ids: Collection<String>, slot: Long): String? = ids.firstOrNull { id ->
        (-SLOTS_APART..SLOTS_APART).any { MessageDigest.isEqual(of(id, slot + it), tag) }
    }
}

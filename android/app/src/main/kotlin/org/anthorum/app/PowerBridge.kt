package org.anthorum.app

import android.content.Context
import android.os.BatteryManager
import android.os.PowerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Battery mode (LSP.16b): the Dart side asks for the power state now and then
/// and drops Typst compiles while the saver is on or the battery is low.
/// Channel `org.anthorum.app/power`, method `powerState` -> {saver, level, charging}.
class PowerBridge(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.anthorum.app/power")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "powerState") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
            val battery = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            val level = battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            result.success(
                mapOf(
                    "saver" to power.isPowerSaveMode,
                    // Integer.MIN_VALUE (or 0 on some emulators) when unknown.
                    "level" to level.takeIf { it in 1..100 },
                    "charging" to battery.isCharging,
                ),
            )
        }
    }

    fun dispose() = channel.setMethodCallHandler(null)
}

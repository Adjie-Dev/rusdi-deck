package app.rusdi.deck

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import io.flutter.plugin.common.EventChannel

/** Isi baterai HP, dikirim setiap kali berubah. */
class Battery(private val context: Context) : EventChannel.StreamHandler {
    private var receiver: BroadcastReceiver? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        var last: Pair<Int, Boolean>? = null
        val started = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                val full = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
                if (level < 0 || full <= 0) return
                val now = level * 100 / full to (intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0)
                // Android juga mengabari suhu dan tegangan, yang tidak dipakai di sini.
                if (now == last) return
                last = now
                events.success(mapOf("level" to now.first, "charging" to now.second))
            }
        }
        receiver = started
        context.registerReceiver(started, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    }

    override fun onCancel(arguments: Any?) {
        receiver?.let(context::unregisterReceiver)
        receiver = null
    }
}

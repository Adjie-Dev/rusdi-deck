package app.rusdi.deck

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator

/** Getaran yang terasa walau HP tergeletak di meja. */
object Buzz {
    private val patterns = mapOf(
        "tap" to longArrayOf(0, 20),
        "once" to longArrayOf(0, 250),
        "twice" to longArrayOf(0, 180, 140, 180),
        "long" to longArrayOf(0, 900),
    )

    fun play(context: Context, name: String) {
        val pattern = patterns[name] ?: patterns.getValue("once")
        @Suppress("DEPRECATION")
        val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(pattern, -1)
        }
    }
}

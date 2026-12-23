package app.rusdi.deck

import android.content.Context
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // Latar ikut mengisi area lubang kamera, supaya tidak ada pita hitam di sana.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        val saved = getSharedPreferences("rusdi", Context.MODE_PRIVATE)
        MethodChannel(messenger, "rusdi/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "name" -> result.success(deviceName())
                "cache" -> result.success(cacheDir.path)
                "load" -> result.success(saved.getString("host", null))
                "save" -> {
                    saved.edit().putString("host", call.arguments as String?).apply()
                    result.success(null)
                }
                "awake" -> {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                    result.success(null)
                }
                "brightness" -> {
                    // Hanya berlaku selama aplikasi ini di depan, setelan HP tidak berubah.
                    val percent = call.arguments as Int?
                    window.attributes = window.attributes.apply {
                        screenBrightness = percent?.let { it / 100f }
                            ?: WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    }
                    result.success(null)
                }
                "vibrate" -> {
                    Buzz.play(this, call.arguments as String)
                    result.success(null)
                }
                "buttons" -> {
                    saved.edit().putString("buttons", call.arguments as String).apply()
                    SoundWidget.refresh(applicationContext)
                    result.success(null)
                }
                "pin" -> result.success(SoundWidget.pin(this))
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "rusdi/battery").setStreamHandler(Battery(this))
        EventChannel(messenger, "rusdi/discovery").setStreamHandler(Discovery(this))
    }

    private fun deviceName(): String =
        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
            ?: "${Build.MANUFACTURER} ${Build.MODEL}"
}

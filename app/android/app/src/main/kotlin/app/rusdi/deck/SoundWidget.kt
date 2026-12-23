package app.rusdi.deck

import android.app.Activity
import android.app.AlertDialog
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import android.widget.Toast
import kotlin.concurrent.thread
import org.json.JSONArray
import org.json.JSONObject

/** Tombol suara di layar utama HP. */
class SoundWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, draw(context, id))
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val edit = Buttons.saved(context).edit()
        for (id in ids) edit.remove("widget.$id")
        edit.apply()
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != PRESS && intent.action != STOP) return super.onReceive(context, intent)
        val tile = if (intent.action == PRESS) intent.getStringExtra("tile") ?: return else null
        Buzz.play(context, "tap")
        val app = context.applicationContext
        val waiting = goAsync()
        thread {
            val trouble = try {
                Remote.press(app, tile, intent.getStringExtra("kind") ?: "down")
            } finally {
                waiting.finish()
            }
            if (trouble != null) {
                Handler(Looper.getMainLooper()).post { Toast.makeText(app, trouble, Toast.LENGTH_LONG).show() }
            }
        }
    }

    companion object {
        private const val PRESS = "app.rusdi.deck.PRESS"
        private const val STOP = "app.rusdi.deck.STOP"
        private const val LOW = 110f

        /** Dipanggil setelah susunan tombol dari PC berubah. */
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, SoundWidget::class.java))
            for (id in ids) manager.updateAppWidget(id, draw(context, id))
            if (ids.isNotEmpty()) manager.notifyAppWidgetViewDataChanged(ids, R.id.grid)
        }

        /** Menawarkan widget ini ke layar utama. `false` kalau peluncurnya tidak mendukung. */
        fun pin(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
            val manager = AppWidgetManager.getInstance(context)
            val widget = ComponentName(context, SoundWidget::class.java)
            return manager.isRequestPinAppWidgetSupported && manager.requestPinAppWidget(widget, null, null)
        }

        fun draw(context: Context, id: Int): RemoteViews {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return views(context, id, true)
            // Setinggi satu baris tidak muat judul, jadi hanya tombolnya.
            return RemoteViews(
                mapOf(SizeF(40f, 40f) to views(context, id, false), SizeF(40f, LOW) to views(context, id, true)),
            )
        }

        private fun views(context: Context, id: Int, titled: Boolean): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.sound_widget)
            val list = Intent(context, SoundWidgetList::class.java)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
            // Alamat yang berbeda membuat tiap widget punya daftar sendiri.
            list.data = Uri.parse(list.toUri(Intent.URI_INTENT_SCHEME))
            views.setRemoteAdapter(R.id.grid, list)
            views.setEmptyView(R.id.grid, R.id.empty)
            views.setViewVisibility(R.id.head, if (titled) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.title, Buttons.of(context, id).first)
            val press = Intent(context, SoundWidget::class.java).setAction(PRESS)
            val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
            val keep = PendingIntent.FLAG_UPDATE_CURRENT
            views.setPendingIntentTemplate(R.id.grid, PendingIntent.getBroadcast(context, 1, press, keep or mutable))
            val stop = Intent(context, SoundWidget::class.java).setAction(STOP)
            val fixed = keep or PendingIntent.FLAG_IMMUTABLE
            views.setOnClickPendingIntent(R.id.stop, PendingIntent.getBroadcast(context, 2, stop, fixed))
            val open = PendingIntent.getActivity(context, 3, Intent(context, MainActivity::class.java), fixed)
            val setup = Intent(context, SoundWidgetSetup::class.java)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                .setData(Uri.parse("rusdi:widget/$id"))
            views.setOnClickPendingIntent(R.id.title, PendingIntent.getActivity(context, 4, setup, fixed))
            views.setOnClickPendingIntent(R.id.empty, open)
            return views
        }
    }
}

/** Tombol yang disimpan aplikasi setiap kali susunannya diterima dari PC. */
object Buttons {
    const val ALL = "Semua suara"

    fun saved(context: Context): SharedPreferences =
        context.getSharedPreferences("rusdi", Context.MODE_PRIVATE)

    fun folders(context: Context): List<JSONObject> =
        saved(context).getString("buttons", null)?.let { JSONArray(it).objects() } ?: emptyList()

    /** Judul dan tombol untuk satu widget. Tanpa folder pilihan, isinya semua suara. */
    fun of(context: Context, id: Int): Pair<String, List<JSONObject>> {
        val all = folders(context)
        val chosen = saved(context).getString("widget.$id", null)
        val folder = all.firstOrNull { it.getString("id") == chosen }
        if (folder != null) return folder.getString("name") to folder.getJSONArray("buttons").objects()
        val sounds = all.flatMap { it.getJSONArray("buttons").objects() }.filter { it.optBoolean("sound") }
        return ALL to sounds.distinctBy { it.getString("tile") }
    }

    private fun JSONArray.objects() = List(length(), ::getJSONObject)
}

class SoundWidgetList : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
        return object : RemoteViewsFactory {
            private var buttons = emptyList<JSONObject>()

            override fun onCreate() {}
            override fun onDestroy() {}
            override fun onDataSetChanged() {
                buttons = Buttons.of(applicationContext, id).second
            }

            override fun getCount() = buttons.size
            override fun getViewTypeCount() = 1
            override fun hasStableIds() = false
            override fun getItemId(position: Int) = position.toLong()
            override fun getLoadingView(): RemoteViews? = null

            override fun getViewAt(position: Int): RemoteViews {
                val views = RemoteViews(packageName, R.layout.sound_widget_button)
                val button = buttons.getOrNull(position) ?: return views
                views.setTextViewText(R.id.label, button.getString("name"))
                views.setInt(R.id.back, "setColorFilter", Color.parseColor(button.getString("color")))
                views.setTextColor(R.id.label, Color.parseColor(button.getString("ink")))
                val press = Intent()
                    .putExtra("tile", button.getString("tile"))
                    .putExtra("kind", button.getString("kind"))
                views.setOnClickFillInIntent(R.id.button, press)
                return views
            }
        }
    }
}

/** Memilih isi widget: semua suara, atau tombol dari satu folder. */
class SoundWidgetSetup : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)
        val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        setResult(RESULT_CANCELED, result)
        if (id == 0) return finish()
        val folders = Buttons.folders(this)
        val names = listOf(Buttons.ALL) + folders.map { it.getString("name") }
        val chosen = Buttons.saved(this).getString("widget.$id", null)
        AlertDialog.Builder(this)
            .setTitle("Isi widget")
            .setSingleChoiceItems(
                names.toTypedArray(), folders.indexOfFirst { it.getString("id") == chosen } + 1,
            ) { dialog, at ->
                val folder = folders.getOrNull(at - 1)?.getString("id")
                Buttons.saved(this).edit().putString("widget.$id", folder).commit()
                val manager = AppWidgetManager.getInstance(this)
                manager.updateAppWidget(id, SoundWidget.draw(this, id))
                manager.notifyAppWidgetViewDataChanged(id, R.id.grid)
                setResult(RESULT_OK, result)
                dialog.dismiss()
            }
            .setOnDismissListener { finish() }
            .show()
    }
}

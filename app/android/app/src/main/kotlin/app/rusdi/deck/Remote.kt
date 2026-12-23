package app.rusdi.deck

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.io.IOException
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager
import org.json.JSONObject

/** Menekan tombol di PC tanpa membuka aplikasi. Dipanggil di luar utas utama. */
object Remote {
    private const val SEARCH_SECONDS = 5L
    private var trusted: Pair<String, SSLContext>? = null

    /** Tanpa [tile] berarti menghentikan semua suara. Jawabannya alasan gagal, atau `null`. */
    fun press(context: Context, tile: String?, kind: String): String? {
        val saved = context.getSharedPreferences("rusdi", Context.MODE_PRIVATE)
        val all = saved.getString("host", null)?.let(::JSONObject)
        val host = all?.optJSONObject("host") ?: return "Buka Rusdi Deck dan sambungkan ke PC dulu."
        val body = JSONObject().put("token", host.getString("token")).put("kind", kind)
        if (tile != null) body.put("tile", tile)
        return try {
            send(host, body)
        } catch (_: IOException) {
            // Alamat PC bisa berganti setelah WiFi dinyalakan ulang.
            val moved = find(context, host.getString("id")) ?: return "PC tidak menjawab. Pastikan menyala dan satu WiFi."
            host.put("address", moved.first).put("port", moved.second)
            saved.edit().putString("host", all.toString()).apply()
            try {
                send(host, body)
            } catch (_: IOException) {
                "PC tidak menjawab. Coba lagi."
            }
        }
    }

    private fun send(host: JSONObject, body: JSONObject): String? {
        val url = URL("https", host.getString("address"), host.getInt("port"), "/tap")
        val connection = url.openConnection() as HttpsURLConnection
        try {
            connection.sslSocketFactory = context(host.getString("fingerprint")).socketFactory
            // Yang dipercaya sidik jari sertifikatnya, bukan namanya.
            connection.setHostnameVerifier { _, _ -> true }
            connection.connectTimeout = 1500
            connection.readTimeout = 4000
            connection.doOutput = true
            connection.setRequestProperty("Connection", "close")
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
            return when (connection.responseCode) {
                200 -> connection.inputStream.use { it.readBytes().decodeToString() }.ifEmpty { null }
                403 -> "PC tidak mengenali HP ini lagi. Sambungkan ulang di Rusdi Deck."
                404 -> "Tombol ini sudah dihapus. Buka Rusdi Deck sebentar supaya daftarnya baru."
                else -> "PC menolak perintah ini."
            }
        } finally {
            connection.disconnect()
        }
    }

    /** Dipakai ulang supaya tekanan berikutnya tidak mengulang jabat tangan dari awal. */
    @Synchronized
    private fun context(fingerprint: String): SSLContext {
        trusted?.let { (known, context) -> if (known == fingerprint) return context }
        val made = SSLContext.getInstance("TLS")
        made.init(null, arrayOf(Pinned(fingerprint)), null)
        trusted = fingerprint to made
        return made
    }

    @SuppressLint("CustomX509TrustManager")
    private class Pinned(private val fingerprint: String) : X509TrustManager {
        override fun checkServerTrusted(chain: Array<X509Certificate>, type: String) {
            val seen = MessageDigest.getInstance("SHA-256").digest(chain[0].encoded)
            if (seen.joinToString("") { "%02x".format(it) } != fingerprint) {
                throw CertificateException("sertifikat PC berbeda dari saat disambungkan")
            }
        }

        override fun checkClientTrusted(chain: Array<X509Certificate>, type: String) =
            throw CertificateException()

        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    private fun find(context: Context, id: String): Pair<String, Int>? {
        val done = CountDownLatch(1)
        var place: Pair<String, Int>? = null
        val search = Discovery(context.applicationContext)
        val main = Handler(Looper.getMainLooper())
        main.post {
            search.onListen(null, object : EventChannel.EventSink {
                override fun success(event: Any?) {
                    val found = event as Map<*, *>
                    if (found["id"] == id) {
                        place = found["address"] as String to found["port"] as Int
                        done.countDown()
                    }
                }

                override fun error(code: String, message: String?, details: Any?) = done.countDown()
                override fun endOfStream() {}
            })
        }
        done.await(SEARCH_SECONDS, TimeUnit.SECONDS)
        main.post { search.onCancel(null) }
        return place
    }
}

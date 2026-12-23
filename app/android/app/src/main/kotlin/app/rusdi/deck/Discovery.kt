package app.rusdi.deck

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/** Mencari PC di WiFi. Android hanya sanggup menanyakan satu alamat pada satu waktu, jadi diantre. */
class Discovery(context: Context) : EventChannel.StreamHandler {
    private val manager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val main = Handler(Looper.getMainLooper())
    private val waiting = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var sink: EventChannel.EventSink? = null
    private var listener: NsdManager.DiscoveryListener? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        val started = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) {
                main.post {
                    waiting.addLast(info)
                    resolveNext()
                }
            }

            override fun onServiceLost(info: NsdServiceInfo) {}
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) {
                main.post { sink?.error("discovery", "kode $code", null) }
            }
        }
        listener = started
        manager.discoverServices("_rusdideck._tcp", NsdManager.PROTOCOL_DNS_SD, started)
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        waiting.clear()
        listener?.let { runCatching { manager.stopServiceDiscovery(it) } }
        listener = null
    }

    @Suppress("DEPRECATION")
    private fun resolveNext() {
        if (resolving) return
        val next = waiting.removeFirstOrNull() ?: return
        resolving = true
        manager.resolveService(next, object : NsdManager.ResolveListener {
            override fun onServiceResolved(info: NsdServiceInfo) {
                val text = { key: String -> info.attributes[key]?.decodeToString() }
                val found = mapOf(
                    "id" to text("id"),
                    "name" to (text("name") ?: info.serviceName),
                    "address" to info.host?.hostAddress,
                    "port" to info.port,
                )
                finish { if (found["id"] != null && found["address"] != null) sink?.success(found) }
            }

            override fun onResolveFailed(info: NsdServiceInfo, code: Int) = finish {}
        })
    }

    private fun finish(report: () -> Unit) {
        main.post {
            report()
            resolving = false
            resolveNext()
        }
    }
}

package com.inspirationinbox.inspiration_next

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.net.Inet6Address
import java.net.InetAddress
import java.util.concurrent.Executors

/**
 * Android port of apple_discovery InboxBrowser. Finds the paired computer
 * after its LAN address changed. Only a host and port are ever taken from
 * the network; the caller keeps connecting with the original certificate pin.
 */
internal object InboxDiscovery {
    const val serviceType = "_inspire-inbox._tcp"

    data class Endpoint(val host: String, val port: Int)

    class Target private constructor(val serviceName: String) {
        fun matches(name: String?, type: String?): Boolean =
            name == serviceName && type?.trim('.') == serviceType

        /** Private IPv4 first, then IPv6 ULA, like the iOS channel. */
        fun pick(hosts: List<String>, port: Int): Endpoint? {
            if (port !in 1..65535) return null
            val v4 = hosts.firstOrNull { privateV4(it) }
            val v6 = hosts.firstOrNull { ula(it) }
            return (v4 ?: v6)?.let { Endpoint(it, port) }
        }

        companion object {
            fun of(fingerprint: String): Target? =
                if (fingerprint.length == 64 && fingerprint.all { it in '0'..'9' || it in 'a'..'f' })
                    Target("Inbox-" + fingerprint.take(20)) else null
        }
    }

    private fun privateV4(host: String): Boolean {
        val parts = host.split('.')
        if (parts.size != 4) return false
        val b = parts.map { p -> p.toIntOrNull()?.takeIf { it in 0..255 && p == it.toString() } ?: return false }
        return b[0] == 10 || (b[0] == 172 && b[1] in 16..31) || (b[0] == 192 && b[1] == 168)
    }

    private fun ula(host: String): Boolean {
        if (':' !in host || !host.all { it.isLetterOrDigit() || it == ':' }) return false
        val raw = runCatching { InetAddress.getByName(host) }.getOrNull() as? Inet6Address ?: return false
        return (raw.address[0].toInt() and 0xfe) == 0xfc
    }

    // ---- Android side: one bounded search at a time ----

    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val resolver by lazy { Executors.newSingleThreadExecutor() }
    @android.annotation.SuppressLint("StaticFieldLeak") // application context only, cleared on finish
    private var active: Search? = null

    class Busy : Exception()

    /** [done] runs on the main thread with an endpoint, or null if not found within [seconds]. */
    fun start(context: Context, target: Target, seconds: Long = 5, done: (Endpoint?) -> Unit) {
        if (active != null) throw Busy()
        val search = Search(context.applicationContext, target, done)
        active = search
        search.begin(seconds)
    }

    // Holds only the application context, for at most one bounded search.
    @android.annotation.SuppressLint("StaticFieldLeak")
    private class Search(val context: Context, val target: Target, val done: (Endpoint?) -> Unit) {
        private val nsd = context.getSystemService(NsdManager::class.java)
        private var lock: WifiManager.MulticastLock? = null
        private var resolving = false
        private var finished = false
        private val timeout = Runnable { finish(null) }

        private val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) { main.post { finish(null) } }
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onServiceLost(info: NsdServiceInfo) {}
            override fun onServiceFound(info: NsdServiceInfo) {
                main.post { if (!finished && !resolving && target.matches(info.serviceName, info.serviceType)) resolve(info) }
            }
        }

        fun begin(seconds: Long) {
            lock = context.getSystemService(WifiManager::class.java)
                ?.createMulticastLock("inspiration-discovery")?.apply { setReferenceCounted(false); acquire() }
            main.postDelayed(timeout, seconds * 1000)
            try {
                nsd.discoverServices(serviceType, NsdManager.PROTOCOL_DNS_SD, listener)
            } catch (_: Exception) {
                finish(null)
            }
        }

        @Suppress("DEPRECATION")
        private fun resolve(info: NsdServiceInfo) {
            resolving = true
            val handle: (NsdServiceInfo?) -> Unit = { resolved ->
                main.post {
                    resolving = false
                    if (resolved != null && !finished && target.matches(resolved.serviceName, resolved.serviceType)) {
                        val hosts = if (Build.VERSION.SDK_INT >= 34) resolved.hostAddresses.mapNotNull { it.hostAddress }
                            else listOfNotNull(resolved.host?.hostAddress)
                        target.pick(hosts.map { it.substringBefore('%') }, resolved.port)?.let { finish(it) }
                    }
                }
            }
            if (Build.VERSION.SDK_INT >= 34) {
                val callback = object : NsdManager.ServiceInfoCallback {
                    override fun onServiceInfoCallbackRegistrationFailed(code: Int) = handle(null)
                    override fun onServiceUpdated(updated: NsdServiceInfo) = handle(updated)
                    override fun onServiceLost() {}
                    override fun onServiceInfoCallbackUnregistered() {}
                }
                serviceCallback = callback
                nsd.registerServiceInfoCallback(info, resolver, callback)
            } else {
                nsd.resolveService(info, object : NsdManager.ResolveListener {
                    override fun onResolveFailed(i: NsdServiceInfo, code: Int) = handle(null)
                    override fun onServiceResolved(i: NsdServiceInfo) = handle(i)
                })
            }
        }

        private var serviceCallback: NsdManager.ServiceInfoCallback? = null

        fun finish(endpoint: Endpoint?) {
            if (finished) return
            finished = true
            main.removeCallbacks(timeout)
            runCatching { nsd.stopServiceDiscovery(listener) }
            if (Build.VERSION.SDK_INT >= 34) serviceCallback?.let { runCatching { nsd.unregisterServiceInfoCallback(it) } }
            serviceCallback = null
            lock?.release()
            if (active === this) active = null
            done(endpoint)
        }
    }
}

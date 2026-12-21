package vn.ttsdash.nav

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Che do thu nghiem (Dev mode): gui cung cac goi du lieu nhu Bluetooth nhung qua Wi-Fi toi ban PC gia lap board
 * (TCP, cong 8765, moi goi co 2 byte do dai little-endian o dau) - giong WifiLink cua app iPhone.
 */
object WifiLink {
    const val PORT = 8765

    private val _ready = MutableStateFlow(false)
    val ready: StateFlow<Boolean> get() = _ready
    private val _status = MutableStateFlow("")
    val status: StateFlow<String> get() = _status
    val isReady: Boolean get() = _ready.value

    private lateinit var app: Context
    private val lock = Any()
    private var gen = 0
    private var sock: Socket? = null
    private var out: OutputStream? = null
    private val trying = HashMap<String, Socket>()
    private val notes = HashMap<String, String>()
    private val writer = Executors.newSingleThreadExecutor { r -> Thread(r, "wifi-writer").apply { isDaemon = true } }
    private val pending = AtomicInteger(0)

    fun init(ctx: Context) { app = ctx.applicationContext }

    /** Thu dong thoi ca hai IP (neu co), IP nao thong truoc thi dung, huy cai con lai. */
    fun connect(h1: String, h2: String) {
        val hosts = ArrayList<String>()
        for (h in listOf(h1, h2)) {
            val t = h.trim()
            if (t.isNotEmpty() && !hosts.contains(t)) hosts.add(t)
        }
        if (hosts.isEmpty()) return
        Prefs.wifiHost = h1.trim()
        Prefs.wifiHost2 = h2.trim()
        disconnect()
        val my = synchronized(lock) { ++gen }
        _status.value = Lf("Đang kết nối tới %s...", hosts.joinToString(" / "))
        AppLog.add("WIFI", "Ket noi toi " + hosts.joinToString(" / "))
        for (h in hosts) thread(name = "wifi-conn-$h", isDaemon = true) { attempt(h, my) }
    }

    fun disconnect() {
        val toClose = ArrayList<Socket>()
        synchronized(lock) {
            gen++
            toClose.addAll(trying.values)
            sock?.let { toClose.add(it) }
            trying.clear(); notes.clear(); sock = null; out = null
        }
        for (s in toClose) try { s.close() } catch (_: Exception) {}
        _ready.value = false
    }

    /** Socket rang buoc voi mang Wi-Fi (de khong bi Android day sang 4G khi Wi-Fi khong co Internet). */
    private fun wifiSocket(): Socket? = try {
        val cm = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        cm.allNetworks.firstOrNull { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true }
            ?.socketFactory?.createSocket()
    } catch (_: Exception) { null }

    private fun attempt(h: String, my: Int) {
        var lastErr = ""
        // Lan 1: rang buoc vao Wi-Fi; lan 2: socket thuong (vd dien thoai dang phat Wi-Fi cho may tinh)
        for (mode in 0..1) {
            val s = (if (mode == 0) wifiSocket() else Socket()) ?: continue
            val ok = synchronized(lock) { if (gen != my) false else { trying[h] = s; true } }
            if (!ok) { try { s.close() } catch (_: Exception) {}; return }
            try {
                s.connect(InetSocketAddress(h, PORT), 5000)
                s.tcpNoDelay = true
                val won = synchronized(lock) {
                    if (gen != my || sock != null) false else {
                        sock = s; out = s.getOutputStream()
                        for ((k, o) in trying) if (k != h) try { o.close() } catch (_: Exception) {}
                        trying.clear(); trying[h] = s
                        true
                    }
                }
                if (!won) { try { s.close() } catch (_: Exception) {}; return }
                _ready.value = true
                _status.value = Lf("Đã kết nối tới PC %s", h)
                AppLog.add("WIFI", "Da ket noi toi PC $h")
                try {   // doc de biet khi PC dong ket noi
                    val buf = ByteArray(256)
                    val ins = s.getInputStream()
                    while (ins.read(buf) >= 0) { /* bo qua */ }
                } catch (_: Exception) {}
                lost(s, h, my)
                return
            } catch (e: Exception) {
                lastErr = e.message ?: e.javaClass.simpleName
                try { s.close() } catch (_: Exception) {}
            }
        }
        synchronized(lock) {
            if (gen != my || sock != null) return
            trying.remove(h)
            notes[h] = lastErr
            val list = notes.keys.sorted().joinToString("; ") { "$it (${notes[it]})" }
            _status.value = Lf("Chưa tới được PC: %s. Kiểm tra: cùng Wi-Fi, đúng IP, đã bấm Cho phép ở tường lửa Windows.", list)
        }
    }

    private fun lost(s: Socket, h: String, my: Int) {
        val was = synchronized(lock) {
            if (sock === s && gen == my) { sock = null; out = null; true } else false
        }
        try { s.close() } catch (_: Exception) {}
        if (was) {
            _ready.value = false
            _status.value = Lf("Mất kết nối tới PC %s", h)
            AppLog.add("WIFI", "Mat ket noi toi PC $h")
        }
    }

    fun send(d: ByteArray) {
        if (!isReady) return
        if (pending.get() > 100) return    // PC khong nhan kip: bo goi, tranh day bo nho
        pending.incrementAndGet()
        writer.execute {
            try {
                val o = out
                if (o != null) {
                    val n = minOf(d.size, 0xFFFF)
                    val f = ByteArray(2 + n)
                    f[0] = (n and 0xFF).toByte()
                    f[1] = (n shr 8).toByte()
                    System.arraycopy(d, 0, f, 2, n)
                    o.write(f)
                    o.flush()
                }
            } catch (_: Exception) {
                val s = synchronized(lock) { sock }
                if (s != null) try { s.close() } catch (_: Exception) {}   // luong doc se bao mat ket noi
            } finally {
                pending.decrementAndGet()
            }
        }
    }
}

/** Chon duong gui goi chi duong: Wi-Fi (PC gia lap) neu dang ket noi, khong thi Bluetooth (board that). */
object Link {
    fun sendNav(d: ByteArray) { if (WifiLink.isReady) WifiLink.send(d) else BleLink.sendNav(d) }
    val hasBacklog: Boolean get() = !WifiLink.isReady && BleLink.hasBacklog
    val maxWrite: Int get() = if (WifiLink.isReady) 240 else BleLink.maxWrite
}

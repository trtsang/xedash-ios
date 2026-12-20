package vn.ttsdash.nav

import android.os.Handler
import android.os.Looper
import java.util.Calendar

/** Dong goi su kien (dong ho, thong bao, nhac) gui cho board qua EVENT characteristic. */
object Events {
    private val main = Handler(Looper.getMainLooper())

    /** Cat chuoi theo so byte UTF-8, khong cat giua ky tu. */
    fun utf8Cut(s: String, maxBytes: Int): ByteArray {
        val clean = s.replace('\n', ' ').replace('\r', ' ').trim()
        val sb = StringBuilder()
        var bytes = 0
        var i = 0
        while (i < clean.length) {
            val cp = clean.codePointAt(i)
            val str = String(Character.toChars(cp))
            val n = str.toByteArray(Charsets.UTF_8).size
            if (bytes + n > maxBytes) break
            sb.append(str); bytes += n
            i += Character.charCount(cp)
        }
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    fun clock(): ByteArray {
        val c = Calendar.getInstance()
        return byteArrayOf(0x20, c.get(Calendar.HOUR_OF_DAY).toByte(), c.get(Calendar.MINUTE).toByte(), c.get(Calendar.SECOND).toByte())
    }

    /** kind: 0 tin nhan, 1 cuoc goi den, 2 cuoc goi nho. */
    fun notification(kind: Int, canAnswer: Boolean, canDecline: Boolean, uid: Long, app: String, title: String, body: String): ByteArray {
        val limit = max(60, BleLink.maxWrite) - 10
        val a = utf8Cut(app, 16)
        val t = utf8Cut(title, 40)
        val room = max(0, min(limit - a.size - t.size, 160))
        val b = utf8Cut(body, room)
        val o = Bytes()
        o.u8(0x21).u8(kind).u8((if (canAnswer) 1 else 0) or (if (canDecline) 2 else 0)).u32(uid)
        o.u8(a.size).u8(t.size).u8(b.size).bytes(a).bytes(t).bytes(b)
        return o.toByteArray()
    }

    fun removed(uid: Long): ByteArray = Bytes().u8(0x22).u32(uid).toByteArray()

    fun music(playing: Boolean, volumePct: Int, durS: Int, elS: Int, title: String, artist: String): ByteArray {
        val limit = max(60, BleLink.maxWrite) - 9
        val t = utf8Cut(title, min(60, limit))
        val a = utf8Cut(artist, max(0, min(40, limit - t.size)))
        val o = Bytes()
        o.u8(0x23).u8((if (playing) 1 else 0) or 2).u8(if (volumePct in 0..100) volumePct else 255)
        o.u16(durS).u16(elS).u8(t.size).u8(a.size).bytes(t).bytes(a)
        return o.toByteArray()
    }

    fun musicClear(): ByteArray = byteArrayOf(0x24)

    private fun max(a: Int, b: Int) = if (a > b) a else b
    private fun min(a: Int, b: Int) = if (a < b) a else b

    // ---- Dong ho dinh ky ----
    private val clockTick = object : Runnable {
        override fun run() {
            if (!BleLink.isReady) return
            BleLink.sendEvent(clock())
            main.postDelayed(this, 5 * 60_000L)
        }
    }

    /** Goi khi board san sang: gui gio + nhac hien tai. */
    fun onReady() {
        main.removeCallbacks(clockTick)
        main.post(clockTick)
        main.postDelayed({ NotifService.instance?.pushMusic() }, 800)
    }

    fun onLost() { main.removeCallbacks(clockTick) }
}

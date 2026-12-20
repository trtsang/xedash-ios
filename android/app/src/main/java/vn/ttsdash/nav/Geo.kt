package vn.ttsdash.nav

import java.text.Normalizer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

data class LL(val lat: Double, val lon: Double)

/** Ma re, trung voi firmware tren board. */
enum class Turn(val code: Int) {
    NONE(0), STRAIGHT(1), LEFT(2), RIGHT(3), SLIGHT_LEFT(4), SLIGHT_RIGHT(5), UTURN(6), ARRIVE(7);

    val symbol: String
        get() = when (this) {
            NONE -> " "
            STRAIGHT -> "↑"
            LEFT -> "←"
            RIGHT -> "→"
            SLIGHT_LEFT -> "↖"
            SLIGHT_RIGHT -> "↗"
            UTURN -> "↶"
            ARRIVE -> "⚑"
        }

    val label: String
        get() = when (this) {
            NONE -> "Không có"
            STRAIGHT -> "Đi thẳng"
            LEFT -> "Rẽ trái"
            RIGHT -> "Rẽ phải"
            SLIGHT_LEFT -> "Chếch trái"
            SLIGHT_RIGHT -> "Chếch phải"
            UTURN -> "Quay đầu"
            ARRIVE -> "Đến nơi"
        }
}

/** Doi Double sang Int an toan (NaN / vo cuc / qua lon khong lam app sap). */
fun safeInt(d: Double): Int = if (d.isNaN() || d.isInfinite()) 0 else max(-1e9, min(1e9, d)).toInt()

object Geo {
    fun distance(a: LL, b: LL): Double {
        val r = 6371000.0
        val p1 = a.lat * PI / 180
        val p2 = b.lat * PI / 180
        val dp = p2 - p1
        val dl = (b.lon - a.lon) * PI / 180
        val h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1.0, sqrt(h)))
    }

    /** Huong di tu a den b, do (0 = Bac, theo chieu kim dong ho). */
    fun bearing(a: LL, b: LL): Double {
        val p1 = a.lat * PI / 180
        val p2 = b.lat * PI / 180
        val dl = (b.lon - a.lon) * PI / 180
        val y = sin(dl) * cos(p2)
        val x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        val deg = atan2(y, x) * 180 / PI
        return (deg + 360) % 360
    }

    /** Chenh lech goc chuan hoa ve (-180, 180]. Duong = re phai, am = re trai. */
    fun angleDelta(from: Double, to: Double): Double {
        var d = (to - from) % 360
        if (d > 180) d -= 360
        if (d <= -180) d += 360
        return d
    }

    fun turnForDelta(d: Double): Turn {
        val a = abs(d)
        if (a < 25) return Turn.STRAIGHT
        if (a < 55) return if (d < 0) Turn.SLIGHT_LEFT else Turn.SLIGHT_RIGHT
        if (a < 150) return if (d < 0) Turn.LEFT else Turn.RIGHT
        return Turn.UTURN
    }
}

/** Giai ma polyline ma hoa (Google/Valhalla): scale = 1e5 hoac 1e6. */
fun decodePolyline(s: String, scale: Double = 1e5): List<LL> {
    val out = ArrayList<LL>()
    var i = 0
    var lat = 0
    var lon = 0
    while (i < s.length) {
        var shift = 0
        var result = 0
        var b: Int
        do {
            b = s[i++].code - 63
            result = result or ((b and 0x1f) shl shift)
            shift += 5
        } while (b >= 0x20 && i < s.length)
        lat += if (result and 1 != 0) (result shr 1).inv() else result shr 1
        shift = 0
        result = 0
        do {
            b = s[i++].code - 63
            result = result or ((b and 0x1f) shl shift)
            shift += 5
        } while (b >= 0x20 && i < s.length)
        lon += if (result and 1 != 0) (result shr 1).inv() else result shr 1
        out.add(LL(lat / scale, lon / scale))
    }
    return out
}

/** Bo dau tieng Viet, ky tu la thanh '?', cat toi da maxLength. */
fun asciiOf(s: String, maxLength: Int): String {
    val replaced = s.replace('đ', 'd').replace('Đ', 'D')
    val folded = Normalizer.normalize(replaced, Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "")
    val sb = StringBuilder()
    for (ch in folded) {
        sb.append(if (ch.code in 0x20..0x7E) ch else '?')
        if (sb.length >= maxLength) break
    }
    return sb.toString()
}

package vn.ttsdash.nav

import java.text.Normalizer
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.PI

/** Mot buoc chi duong lay tu Routes API. */
class StepInfo(val points: List<LL>, val instruction: String, val maneuver: String, val street: String = "")

/** motorway: diem lay mau doc cac doan cao toc cua tuyen (de bat may chu tranh ra o lan hoi sau); hasMotorway: tuyen co cao toc. */
class RouteResult(val steps: List<StepInfo>, val distanceM: Double, val durationS: Double, val hasMotorway: Boolean = false, val motorway: List<LL> = emptyList())

class Maneuver(val along: Double, val turn: Turn, val street: String, val raw: String = "")

class Progress(val along: Double, val offset: Double, val segment: Int)

class MapData(
    var heading: Int = 0,
    var arrivalMinutes: Int = 0xFFFF,
    var speedKmh: Int = 0xFFFF,
    val range: Int,
    val points: List<Pair<Int, Int>>,
    val maneuverIndex: Int?,
    val endsAtDestination: Boolean,
) {
    /** Goi 0x02: [02, co, tam nhin u16, so diem, chi so diem re, (x int16, y int16) * N, huong u16, gio den u16, toc do u16]. */
    fun encode(): ByteArray {
        val b = Bytes()
        b.u8(0x02).u8(if (endsAtDestination) 1 else 0).u16(range).u8(points.size).u8(maneuverIndex ?: 0xFF)
        for ((x, y) in points) b.s16(x).s16(y)
        b.u16(((heading % 360) + 360) % 360).u16(arrivalMinutes).u16(speedKmh)
        return b.toByteArray()
    }
}

class Bytes {
    private val o = java.io.ByteArrayOutputStream()
    fun u8(v: Int): Bytes { o.write(v and 0xFF); return this }
    fun u16(v: Int): Bytes { val x = v.coerceIn(0, 65535); o.write(x and 0xFF); o.write(x shr 8); return this }
    fun s16(v: Int): Bytes { val x = v.coerceIn(-32768, 32767); o.write(x and 0xFF); o.write((x shr 8) and 0xFF); return this }
    fun u32(v: Long): Bytes { val x = v.coerceIn(0L, 0xFFFFFFFFL); for (i in 0..3) o.write(((x shr (8 * i)) and 0xFF).toInt()); return this }
    fun bytes(d: ByteArray): Bytes { o.write(d); return this }
    fun toByteArray(): ByteArray = o.toByteArray()
}

class NavPacket(val turn: Turn, val distanceToTurn: Int, val etaMinutes: Int, val remainingMeters: Int, val street: String) {
    /** byte0 = 0x01 | turn | khoang cach den cho re u16 | ETA phut u16 | quang duong con lai u32 | ten duong ASCII (toi da 39) */
    fun encode(): ByteArray {
        val b = Bytes()
        b.u8(0x01).u8(turn.code).u16(max(0, distanceToTurn)).u16(max(0, etaMinutes)).u32(max(0, remainingMeters).toLong())
        b.bytes(asciiOf(street, 39).toByteArray(Charsets.US_ASCII))
        return b.toByteArray()
    }

    companion object {
        fun clearPacket() = byteArrayOf(0x00)
    }
}

/** Tuyen duong da lam phang: danh sach diem, quang duong tich luy, cac cho re. */
class RoutePlan(route: RouteResult, destinationName: String) {
    val coords: List<LL>
    val cum: DoubleArray
    val maneuvers: List<Maneuver>
    val total: Double
    val travelTime: Double
    val displayCoords: List<LL>

    init {
        val pts = ArrayList<LL>()
        val stepStart = ArrayList<Int>()
        for (step in route.steps) {
            // Diem dau buoc nay trung diem cuoi buoc truoc (khong them lan nua): cho re la CHINH diem do, khong phai diem ke tiep
            val f = step.points.firstOrNull()
            val l = pts.lastOrNull()
            stepStart.add(if (f != null && l != null && Geo.distance(l, f) < 0.5) pts.size - 1 else pts.size)
            for (c in step.points) {
                val last = pts.lastOrNull()
                if (last != null && Geo.distance(last, c) < 0.5) continue
                pts.add(c)
            }
        }
        coords = pts
        val cumulative = DoubleArray(pts.size)
        for (i in 1 until pts.size) cumulative[i] = cumulative[i - 1] + Geo.distance(pts[i - 1], pts[i])
        cum = cumulative
        total = if (pts.isEmpty()) 0.0 else cumulative[pts.size - 1]
        travelTime = route.durationS
        val stride = max(1, pts.size / 1500)
        val disp = ArrayList<LL>()
        var i0 = 0
        while (i0 < pts.size) { disp.add(pts[i0]); i0 += stride }
        if (pts.isNotEmpty() && disp.last() != pts.last()) disp.add(pts.last())
        displayCoords = disp

        val list = ArrayList<Maneuver>()
        val lastIdx = max(0, pts.size - 1)
        for ((k, step) in route.steps.withIndex()) {
            if (k == 0) continue
            val idx = min(stepStart[k], lastIdx)
            if (idx <= 0 || idx >= lastIdx) continue
            var back = idx - 1
            while (back > 0 && cumulative[idx] - cumulative[back] < 8) back -= 1
            var fwd = idx + 1
            while (fwd < lastIdx && cumulative[fwd] - cumulative[idx] < 8) fwd += 1
            val inB = Geo.bearing(pts[back], pts[idx])
            val outB = Geo.bearing(pts[idx], pts[fwd])
            val geoTurn = Geo.turnForDelta(Geo.angleDelta(inB, outB))
            val parts = splitInstruction(step.instruction)
            // Uu tien: loai re do Routes API bao -> loi chi dan -> hinh hoc
            val t = turnFromManeuver(step.maneuver) ?: turnFromText(parts.first) ?: geoTurn
            list.add(Maneuver(cumulative[idx], t, step.street.ifEmpty { parts.second }, step.instruction))
        }
        list.add(Maneuver(if (pts.isEmpty()) 0.0 else cumulative[pts.size - 1], Turn.ARRIVE, destinationName))
        maneuvers = list
    }

    fun progress(c: LL, hint: Int): Progress {
        if (coords.size <= 1) return Progress(0.0, 0.0, 0)
        fun search(lo: Int, hi: Int): Progress {
            var best = Progress(0.0, Double.POSITIVE_INFINITY, lo)
            val a0 = max(0, lo)
            val b0 = min(coords.size - 1, hi)
            if (a0 >= b0) return best
            for (i in a0 until b0) {
                val a = coords[i]
                val b = coords[i + 1]
                val k = cos(a.lat * PI / 180) * 111_320.0
                val bx = (b.lon - a.lon) * k
                val by = (b.lat - a.lat) * 110_540.0
                val px = (c.lon - a.lon) * k
                val py = (c.lat - a.lat) * 110_540.0
                val len2 = bx * bx + by * by
                val t = if (len2 > 0) min(1.0, max(0.0, (px * bx + py * by) / len2)) else 0.0
                val d = hypot(px - t * bx, py - t * by)
                if (d < best.offset) best = Progress(cum[i] + t * (cum[i + 1] - cum[i]), d, i)
            }
            return best
        }
        val local = search(hint - 30, hint + 250)
        if (local.offset < 40) return local
        val global = search(0, coords.size - 1)
        return if (global.offset < local.offset) global else local
    }

    fun coordinate(atDistance: Double): Pair<LL, Double> {
        if (coords.size <= 1) return Pair(coords.firstOrNull() ?: LL(0.0, 0.0), 0.0)
        val d = min(max(0.0, atDistance), total)
        var lo = 0
        var hi = cum.size - 1
        while (hi - lo > 1) {
            val mid = (lo + hi) / 2
            if (cum[mid] <= d) lo = mid else hi = mid
        }
        val seg = max(cum[hi] - cum[lo], 0.0001)
        val t = (d - cum[lo]) / seg
        val a = coords[lo]
        val b = coords[hi]
        return Pair(LL(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t), Geo.bearing(a, b))
    }

    fun packet(along: Double): NavPacket {
        val remaining = max(0.0, total - along)
        val eta = if (total > 0) safeInt(ceil(travelTime * (remaining / total) / 60)) else 0
        if (remaining < 25) {
            return NavPacket(Turn.ARRIVE, safeInt(remaining), 0, safeInt(remaining), maneuvers.lastOrNull()?.street ?: "")
        }
        val m = maneuvers.firstOrNull { it.along > along + 3 } ?: maneuvers.last()
        return NavPacket(m.turn, safeInt(max(0.0, m.along - along)), eta, safeInt(remaining), m.street)
    }

    /** Lay doan duong phia truoc xe, doi sang met (goc = xe, +y = huong xe di, +x = ben phai), rut gon con <= maxPoints diem. */
    fun mapData(c: LL, heading: Double, along: Double, range: Double, maxPoints: Int): MapData {
        val endAlong = min(total, along + range * 3.6)
        val nextMan = maneuvers.firstOrNull { it.along > along + 3 && it.along < endAlong && it.turn != Turn.ARRIVE }

        val coordsOut = ArrayList<LL>()
        coordsOut.add(c)
        val forced = HashSet<Int>()
        coordsOut.add(coordinate(along).first)
        var lastAlong = along
        val first = cum.indexOfFirst { it > along }
        if (first >= 0) {
            var i = first
            while (i < coords.size && cum[i] < endAlong) {
                coordsOut.add(coords[i])
                if (nextMan != null && abs(cum[i] - nextMan.along) < 0.01) forced.add(coordsOut.size - 1)
                lastAlong = cum[i]
                i++
            }
        }
        if (lastAlong < endAlong - 0.5) coordsOut.add(coordinate(endAlong).first)

        val th = heading * PI / 180
        val cs = cos(th)
        val sn = sin(th)
        val kx = cos(c.lat * PI / 180) * 111_320.0
        val local = coordsOut.map { p ->
            val dx = (p.lon - c.lon) * kx
            val dy = (p.lat - c.lat) * 110_540.0
            Pair(dx * cs - dy * sn, dx * sn + dy * cs)
        }

        var limit = local.size
        val xLim = range * 2.8
        val yLim = range * 1.5
        for (i in 1 until max(1, local.size)) {
            if (abs(local[i].first) > xLim || local[i].second > yLim) {
                limit = i + 1
                break
            }
        }
        val view = local.take(limit)
        val forcedV = forced.filter { it < view.size }.toSet()

        var tol = 2.0
        var kept = simplify(view, forcedV, tol)
        var guard = 0
        while (kept.size > maxPoints && guard < 40) {
            tol *= 1.35
            kept = simplify(view, forcedV, tol)
            guard++
        }
        if (kept.size > maxPoints) {
            val must = HashSet<Int>()
            must.add(kept.first()); must.add(kept.last())
            for (f in forcedV) if (kept.contains(f)) must.add(f)
            val extra = kept.filter { !must.contains(it) }
            val room = max(0, maxPoints - must.size)
            val pick = HashSet(must)
            if (room > 0 && extra.isNotEmpty()) {
                val step = extra.size.toDouble() / room
                for (k in 0 until room) pick.add(extra[min(extra.size - 1, (k * step).toInt())])
            }
            kept = kept.filter { pick.contains(it) }
        }
        val pts = kept.map { Pair(safeInt(Math.round(view[it].first).toDouble()), safeInt(Math.round(view[it].second).toDouble())) }
        var manIdx: Int? = null
        val f = forcedV.minOrNull()
        if (f != null) {
            val k = kept.indexOf(f)
            if (k >= 0) manIdx = k
        }
        return MapData(range = safeInt(Math.round(range).toDouble()), points = pts, maneuverIndex = manIdx,
            endsAtDestination = endAlong >= total - 0.5 && limit == local.size)
    }

    companion object {
        /** Tach loi chi dan thanh hanh dong + ten duong ("Rẽ phải vào Nguyễn Huệ" / "Turn right onto Main St"). */
        fun splitInstruction(text: String): Pair<String, String> {
            val markers = listOf(" vào ", " trên ", " theo ", " tới ", " onto ", " on ", " toward ", " towards ")
            var best = -1
            var bestLen = 0
            for (m in markers) {
                val i = text.indexOf(m, ignoreCase = true)
                if (i >= 0 && (best < 0 || i < best)) { best = i; bestLen = m.length }
            }
            if (best < 0) return Pair(text, "")
            val action = text.substring(0, best)
            val street = text.substring(best + bestLen).trim { it == ' ' || it == '.' || it == ',' || it == ';' || it == ':' }
            return Pair(action, street)
        }

        fun fold(s: String): String =
            Normalizer.normalize(s.replace('đ', 'd').replace('Đ', 'D'), Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase()

        fun turnFromText(action: String): Turn? {
            val t = fold(action)
            if (listOf("diem den", "destination", "arrive", "da den", "den noi").any { t.contains(it) }) return null
            fun has(keys: List<String>) = keys.any { t.contains(it) }
            if (has(listOf("quay dau", "u-turn", "u turn"))) return Turn.UTURN
            val left = has(listOf("trai", "left"))
            val right = has(listOf("phai", "right"))
            val slight = has(listOf("chech", "slight", "bear", "keep", "giu ben", "di cheo"))
            if (left && !right) return if (slight) Turn.SLIGHT_LEFT else Turn.LEFT
            if (right && !left) return if (slight) Turn.SLIGHT_RIGHT else Turn.RIGHT
            if (has(listOf("thang", "straight", "continue", "tiep tuc", "head"))) return Turn.STRAIGHT
            return null
        }

        /** Loai re cua Valhalla ("V" + so): xem tai lieu maneuver type. */
        fun turnFromManeuver(m: String): Turn? = when (m) {
            "V9", "V18", "V20", "V23" -> Turn.SLIGHT_RIGHT
            "V16", "V19", "V21", "V24" -> Turn.SLIGHT_LEFT
            "V10", "V11" -> Turn.RIGHT
            "V14", "V15" -> Turn.LEFT
            "V12", "V13" -> Turn.UTURN
            "V7", "V8", "V17", "V22", "V25", "V37", "V38" -> Turn.STRAIGHT
            else -> null
        }

        /** Douglas-Peucker, giu nguyen cac diem bat buoc (forced). Tra ve chi so cac diem giu lai. */
        fun simplify(p: List<Pair<Double, Double>>, forced: Set<Int>, tol: Double): List<Int> {
            val n = p.size
            if (n <= 2) return (0 until n).toList()
            val keep = BooleanArray(n)
            keep[0] = true
            keep[n - 1] = true
            for (f in forced) if (f in 1 until n - 1) keep[f] = true

            fun segDist(i: Int, a: Int, b: Int): Double {
                val (ax, ay) = p[a]
                val (bx, by) = p[b]
                val (px, py) = p[i]
                val vx = bx - ax
                val vy = by - ay
                val len2 = vx * vx + vy * vy
                val t = if (len2 > 0) max(0.0, min(1.0, ((px - ax) * vx + (py - ay) * vy) / len2)) else 0.0
                return hypot(px - (ax + t * vx), py - (ay + t * vy))
            }
            fun dp(lo: Int, hi: Int) {
                if (hi - lo <= 1) return
                var best = -1.0
                var idx = -1
                for (i in (lo + 1) until hi) {
                    val d = segDist(i, lo, hi)
                    if (d > best) { best = d; idx = i }
                }
                if (best > tol && idx >= 0) {
                    keep[idx] = true
                    dp(lo, idx)
                    dp(idx, hi)
                }
            }
            val anchors = (0 until n).filter { keep[it] }
            for (k in 0 until anchors.size - 1) dp(anchors[k], anchors[k + 1])
            return (0 until n).filter { keep[it] }
        }
    }
}

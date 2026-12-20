package vn.ttsdash.nav

import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.PI
import kotlin.math.roundToInt

/** Duong nhanh + ho nuoc quanh xe tu OpenStreetMap (Overpass), goi 0x03 / 0x04 cho board. */
class SideRoadStore {
    class RoadWay(val pts: List<LL>, val weight: Double)

    private val lock = Any()
    private var ways: List<RoadWay> = emptyList()
    private var waters: List<List<LL>> = emptyList()
    private var center: LL? = null
    private var loading = false
    private var lastLoad = 0L
    private var failedAt = 0L
    private var failStreak = 0
    @Volatile var lastError = ""
        private set
    val count: Int get() = synchronized(lock) { ways.size }

    private val http = OkHttpClient.Builder()
        .connectTimeout(8, TimeUnit.SECONDS).readTimeout(12, TimeUnit.SECONDS).build()

    /** Tai lai khi xe di xa tam > 300 m hoac sau 5 phut. Khong chan. */
    fun ensureLoaded(c: LL) {
        val now = System.currentTimeMillis()
        synchronized(lock) {
            val fresh = center?.let { Geo.distance(it, c) < 300 } == true && now - lastLoad < 300_000
            val backoff = if (failStreak == 0) 0L else min(30_000L, 5_000L * (1 shl min(failStreak - 1, 3)))
            if (loading || now - failedAt < backoff || fresh) return
            loading = true
        }
        Thread {
            val res = fetch(c, 650.0)
            synchronized(lock) {
                loading = false
                if (res != null) {
                    ways = res.first
                    waters = res.second
                    center = c
                    lastLoad = System.currentTimeMillis()
                    failStreak = 0
                    lastError = ""
                    AppLog.add("DUONG", "OSM: ${res.first.size} duong, ${res.second.size} vung nuoc")
                } else {
                    failedAt = System.currentTimeMillis()
                    failStreak++
                    lastError = if (ways.isEmpty() && waters.isEmpty()) "khong tai duoc OSM" else ""
                }
            }
        }.start()
    }

    fun reset() = synchronized(lock) {
        ways = emptyList(); waters = emptyList(); center = null; lastLoad = 0; failedAt = 0; failStreak = 0
    }

    private val servers = listOf(
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
        "https://overpass.openstreetmap.fr/api/interpreter",
    )

    /** Goi tat ca may chu dong thoi, lay ket qua dung dau tien. */
    private fun fetch(c: LL, radius: Double): Pair<List<RoadWay>, List<List<LL>>>? {
        val classes = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"
        val dLat = radius / 110_540.0
        val dLon = radius / (111_320.0 * max(0.2, cos(c.lat * PI / 180)))
        val a = "(${c.lat - dLat},${c.lon - dLon},${c.lat + dLat},${c.lon + dLon})"
        val q = "[out:json][timeout:10];(way[\"highway\"~\"^($classes)$\"]$a;way[\"natural\"=\"water\"]$a;way[\"landuse\"=\"reservoir\"]$a;relation[\"natural\"=\"water\"]$a;);out geom qt 4000;"
        val result = CompletableFuture<Pair<List<RoadWay>, List<List<LL>>>?>()
        val pending = java.util.concurrent.atomic.AtomicInteger(servers.size)
        val calls = ArrayList<okhttp3.Call>()
        for (s in servers) {
            val body = FormBody.Builder().add("data", q).build()
            val req = Request.Builder().url(s).post(body)
                .header("User-Agent", "TTSDash-Android/0.1 (xe dien, man hinh phu)").build()
            val call = http.newCall(req)
            synchronized(calls) { calls.add(call) }
            Thread {
                var ok: Pair<List<RoadWay>, List<List<LL>>>? = null
                try {
                    call.execute().use { r ->
                        if (r.code == 200) ok = parse(r.body?.string() ?: "")
                    }
                } catch (_: Exception) { }
                if (ok != null) {
                    if (result.complete(ok)) synchronized(calls) { calls.forEach { it.cancel() } }
                } else if (pending.decrementAndGet() == 0) {
                    result.complete(null)
                }
            }.start()
        }
        return try { result.get(15, TimeUnit.SECONDS) } catch (_: Exception) { null }
    }

    private fun parse(text: String): Pair<List<RoadWay>, List<List<LL>>>? {
        val root = try { JSONObject(text) } catch (_: Exception) { return null }
        val els = root.optJSONArray("elements") ?: return null
        val remark = root.optString("remark", "").lowercase()
        if (remark.contains("error") || remark.contains("timed out") || remark.contains("out of memory")) return null
        val roads = ArrayList<RoadWay>()
        val waters = ArrayList<List<LL>>()
        for (i in 0 until els.length()) {
            val e = els.optJSONObject(i) ?: continue
            val type = e.optString("type")
            val tags = e.optJSONObject("tags")
            if (type == "way") {
                val g = e.optJSONArray("geometry") ?: continue
                val pts = coords(g)
                val hw = tags?.optString("highway", "") ?: ""
                if (hw.isNotEmpty()) {
                    val w = roadWeight(hw, tags)
                    if (pts.size >= 2 && w != null) roads.add(RoadWay(pts, w))
                } else if (pts.size >= 4 && abs(pts.first().lat - pts.last().lat) < 1e-9 && abs(pts.first().lon - pts.last().lon) < 1e-9) {
                    waters.add(pts)
                }
            } else if (type == "relation") {
                val members = e.optJSONArray("members") ?: continue
                val pieces = ArrayList<List<LL>>()
                for (k in 0 until members.length()) {
                    val m = members.optJSONObject(k) ?: continue
                    if (m.optString("role") != "outer") continue
                    val g = m.optJSONArray("geometry") ?: continue
                    val pts = coords(g)
                    if (pts.size >= 2) pieces.add(pts)
                }
                waters.addAll(stitch(pieces))
            }
        }
        return Pair(roads, waters)
    }

    private fun coords(g: org.json.JSONArray): List<LL> {
        val out = ArrayList<LL>(g.length())
        for (i in 0 until g.length()) {
            val p = g.optJSONObject(i) ?: continue
            if (p.has("lat") && p.has("lon")) out.add(LL(p.getDouble("lat"), p.getDouble("lon")))
        }
        return out
    }

    private fun roadWeight(hw: String, tags: JSONObject?): Double? {
        fun tag(k: String) = tags?.optString(k, "") ?: ""
        val tunnel = tag("tunnel")
        if (tunnel.isNotEmpty() && tunnel != "no") return null
        val access = tag("access")
        if (access == "private" || access == "no") return null
        if (tag("area") == "yes") return null
        val layer = tag("layer").toIntOrNull()
        if (layer != null && layer < 0) return null
        if (hw == "service" && tag("service") in listOf("parking_aisle", "driveway", "drive-through", "emergency_access")) return null
        return when (hw) {
            "motorway", "trunk", "motorway_link", "trunk_link" -> 2.2
            "primary", "primary_link" -> 2.0
            "secondary", "secondary_link" -> 1.7
            "tertiary", "tertiary_link" -> 1.4
            "residential", "unclassified", "living_street" -> 1.1
            else -> 0.8
        }
    }

    private fun same(a: LL, b: LL) = abs(a.lat - b.lat) < 1e-9 && abs(a.lon - b.lon) < 1e-9

    private fun stitch(input: List<List<LL>>): List<List<LL>> {
        val pool = ArrayList(input)
        val rings = ArrayList<List<LL>>()
        while (pool.isNotEmpty()) {
            val cur = ArrayList(pool.removeAt(pool.size - 1))
            var guardN = 0
            while (!same(cur.first(), cur.last()) && guardN < 64) {
                guardN++
                var joined = false
                for (i in pool.indices) {
                    val p = pool[i]
                    if (same(cur.last(), p.first())) { cur.addAll(p.drop(1)); pool.removeAt(i); joined = true; break }
                    if (same(cur.last(), p.last())) { cur.addAll(p.reversed().drop(1)); pool.removeAt(i); joined = true; break }
                }
                if (!joined) break
            }
            if (cur.size >= 4 && same(cur.first(), cur.last())) rings.add(cur)
        }
        return rings
    }

    // ---- Goi 0x03 / 0x04 ----

    private class Win(val xmax: Double, val ymin: Double, val ymax: Double)

    private fun toLocal(way: List<LL>, c: LL, cs: Double, sn: Double, kx: Double): List<Pair<Double, Double>> =
        way.map { p ->
            val dx = (p.lon - c.lon) * kx
            val dy = (p.lat - c.lat) * 110_540.0
            Pair(dx * cs - dy * sn, dx * sn + dy * cs)
        }

    fun packets(c: LL, heading: Double, range: Double, maxWrite: Int): List<ByteArray> {
        val ws: List<RoadWay>
        val wt: List<List<LL>>
        synchronized(lock) { ws = ways; wt = waters }
        val th = heading * PI / 180
        val cs = cos(th)
        val sn = kotlin.math.sin(th)
        val kx = cos(c.lat * PI / 180) * 111_320.0
        val w = Win(range * 2.3, -range * 0.62, range * 1.2)
        val limit = max(60, min(maxWrite, 240))
        val out = ArrayList<ByteArray>()
        out += chunk(0x04, waterPolys(wt, c, cs, sn, kx, range, w), limit)
        out += chunk(0x03, roadPolys(ws, c, cs, sn, kx, range, w), limit)
        return out
    }

    private fun roadPolys(ways: List<RoadWay>, c: LL, cs: Double, sn: Double, kx: Double, range: Double, w: Win): List<List<Pair<Int, Int>>> {
        if (ways.isEmpty()) return emptyList()
        val runs = ArrayList<Pair<List<Pair<Double, Double>>, Double>>()
        for (rw in ways) {
            val local = toLocal(rw.pts, c, cs, sn, kx)
            var cur = ArrayList<Pair<Double, Double>>()
            fun flush() {
                if (cur.size >= 2) runs.add(Pair(cur, rw.weight))
                cur = ArrayList()
            }
            for (i in 1 until local.size) {
                val seg = clip(local[i - 1], local[i], w.xmax, w.ymin, w.ymax)
                if (seg == null) { flush(); continue }
                val (a, b) = seg
                val last = cur.lastOrNull()
                if (last != null && abs(last.first - a.first) < 0.01 && abs(last.second - a.second) < 0.01) {
                    cur.add(b)
                } else {
                    flush()
                    cur.add(a); cur.add(b)
                }
            }
            flush()
        }
        class Item(val pts: List<Pair<Int, Int>>, val score: Double)
        val items = ArrayList<Item>()
        for ((r, weight) in runs) {
            val idx = RoutePlan.simplify(r, emptySet(), 2.5)
            val pts = idx.map { Pair(r[it].first.roundToInt(), r[it].second.roundToInt()) }
            var len = 0.0
            for (k in 1 until r.size) len += hypot(r[k].first - r[k - 1].first, r[k].second - r[k - 1].second)
            if (len < max(12.0, range * 0.12) || pts.size < 2) continue
            val cy = range * 0.4
            val dmin = r.minOf { hypot(it.first, it.second - cy) }
            items.add(Item(pts, dmin / weight))
        }
        items.sortBy { it.score }
        val chosen = ArrayList<List<Pair<Int, Int>>>()
        var total = 0
        for (it in items) {
            if (chosen.size >= 32) break
            var p = it.pts
            if (p.size > 16) {
                val step = (p.size - 1).toDouble() / 15.0
                val src = p
                p = (0 until 16).map { k -> src[min(src.size - 1, (k * step).roundToInt())] }
            }
            if (total + p.size > 200) continue
            chosen.add(p)
            total += p.size
        }
        return chosen
    }

    private fun waterPolys(waters: List<List<LL>>, c: LL, cs: Double, sn: Double, kx: Double, range: Double, w: Win): List<List<Pair<Int, Int>>> {
        if (waters.isEmpty()) return emptyList()
        class Item(val pts: List<Pair<Int, Int>>, val area: Double)
        val items = ArrayList<Item>()
        for (ring in waters) {
            val local = ArrayList(toLocal(ring, c, cs, sn, kx))
            if (local.size >= 2 && abs(local.first().first - local.last().first) < 0.01 && abs(local.first().second - local.last().second) < 0.01) local.removeAt(local.size - 1)
            if (local.size < 3) continue
            val clipped = clipPolygon(local, w.xmax, w.ymin, w.ymax)
            if (clipped.size < 3) continue
            val idx = RoutePlan.simplify(clipped, emptySet(), max(2.5, range * 0.02))
            val pts = idx.map { Pair(clipped[it].first.roundToInt(), clipped[it].second.roundToInt()) }
            if (pts.size < 3) continue
            var a = 0.0
            for (i in pts.indices) {
                val p = pts[i]
                val q = pts[(i + 1) % pts.size]
                a += (p.first.toDouble() * q.second - q.first.toDouble() * p.second)
            }
            val area = abs(a) / 2
            if (area < max(80.0, range * range * 0.004)) continue
            items.add(Item(pts, area))
        }
        items.sortByDescending { it.area }
        val chosen = ArrayList<List<Pair<Int, Int>>>()
        var total = 0
        for (it in items) {
            if (chosen.size >= 8) break
            if (total + it.pts.size > 160) continue
            chosen.add(it.pts)
            total += it.pts.size
        }
        return chosen
    }

    /** Chia thanh cac goi <= limit byte; luon tra ve it nhat 1 goi (rong) de board xoa du lieu cu. */
    private fun chunk(code: Int, polys: List<List<Pair<Int, Int>>>, limit: Int): List<ByteArray> {
        val chunks = ArrayList<List<List<Pair<Int, Int>>>>()
        var cur = ArrayList<List<Pair<Int, Int>>>()
        var size = 3
        for (p in polys) {
            val sz = 1 + 4 * p.size
            if (size + sz > limit && cur.isNotEmpty()) {
                chunks.add(cur); cur = ArrayList(); size = 3
            }
            cur.add(p); size += sz
        }
        if (cur.isNotEmpty()) chunks.add(cur)
        if (chunks.isEmpty()) chunks.add(emptyList())
        return chunks.mapIndexed { i, ch ->
            val b = Bytes()
            b.u8(code).u8((if (i == 0) 1 else 0) or (if (i == chunks.size - 1) 2 else 0)).u8(ch.size)
            for (p in ch) {
                b.u8(p.size)
                for ((x, y) in p) { b.s16(x); b.s16(y) }
            }
            b.toByteArray()
        }
    }

    companion object {
        fun clipPolygon(poly: List<Pair<Double, Double>>, xmax: Double, ymin: Double, ymax: Double): List<Pair<Double, Double>> {
            fun clipEdge(
                pts: List<Pair<Double, Double>>,
                inside: (Pair<Double, Double>) -> Boolean,
                intersect: (Pair<Double, Double>, Pair<Double, Double>) -> Pair<Double, Double>,
            ): List<Pair<Double, Double>> {
                val out = ArrayList<Pair<Double, Double>>()
                if (pts.isEmpty()) return out
                var prev = pts.last()
                for (cur in pts) {
                    if (inside(cur)) {
                        if (!inside(prev)) out.add(intersect(prev, cur))
                        out.add(cur)
                    } else if (inside(prev)) {
                        out.add(intersect(prev, cur))
                    }
                    prev = cur
                }
                return out
            }
            fun atX(x: Double) = { a: Pair<Double, Double>, b: Pair<Double, Double> ->
                val t = (x - a.first) / (b.first - a.first); Pair(x, a.second + t * (b.second - a.second))
            }
            fun atY(y: Double) = { a: Pair<Double, Double>, b: Pair<Double, Double> ->
                val t = (y - a.second) / (b.second - a.second); Pair(a.first + t * (b.first - a.first), y)
            }
            var p = poly
            p = clipEdge(p, { it.first >= -xmax }, atX(-xmax)); if (p.isEmpty()) return p
            p = clipEdge(p, { it.first <= xmax }, atX(xmax)); if (p.isEmpty()) return p
            p = clipEdge(p, { it.second >= ymin }, atY(ymin)); if (p.isEmpty()) return p
            p = clipEdge(p, { it.second <= ymax }, atY(ymax))
            return p
        }

        /** Liang-Barsky. */
        fun clip(a: Pair<Double, Double>, b: Pair<Double, Double>, xmax: Double, ymin: Double, ymax: Double):
            Pair<Pair<Double, Double>, Pair<Double, Double>>? {
            var t0 = 0.0
            var t1 = 1.0
            val dx = b.first - a.first
            val dy = b.second - a.second
            val p = doubleArrayOf(-dx, dx, -dy, dy)
            val q = doubleArrayOf(a.first + xmax, xmax - a.first, a.second - ymin, ymax - a.second)
            for (i in 0 until 4) {
                if (p[i] == 0.0) {
                    if (q[i] < 0) return null
                } else {
                    val t = q[i] / p[i]
                    if (p[i] < 0) { if (t > t1) return null; if (t > t0) t0 = t }
                    else { if (t < t0) return null; if (t < t1) t1 = t }
                }
            }
            return Pair(Pair(a.first + t0 * dx, a.second + t0 * dy), Pair(a.first + t1 * dx, a.second + t1 * dy))
        }
    }
}

/** Nhat ky don gian trong bo nho (xem trong Cai dat). */
object AppLog {
    private val lines = ArrayDeque<String>()
    @Synchronized fun add(tag: String, msg: String) {
        val t = java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US).format(java.util.Date())
        lines.addLast("$t [$tag] $msg")
        while (lines.size > 300) lines.removeFirst()
        android.util.Log.d("TTSDash", "[$tag] $msg")
    }
    @Synchronized fun text(): String = lines.joinToString("\n")
}

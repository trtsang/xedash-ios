package vn.ttsdash.nav

import okhttp3.OkHttpClient
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

class PlaceHit(val name: String, val address: String, val loc: LL)

/**
 * Tim kiem + chi duong mien phi, khong can khoa API / the thanh toan:
 *  - Tim kiem: Photon (komoot, du lieu OSM), du phong Nominatim
 *  - Chi duong: Valhalla (may chu cong cong cua OpenStreetMap Germany / FOSSGIS)
 * Goi tu luong nen (khong goi tu luong chinh).
 */
object OsmApi {
    private val http = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS).readTimeout(25, TimeUnit.SECONDS).build()
    private const val UA = "TTSDash-Android/0.2 (xe dien, man hinh phu)"

    class ApiException(msg: String) : Exception(msg)

    private fun get(url: okhttp3.HttpUrl): String {
        val req = Request.Builder().url(url).header("User-Agent", UA).header("Accept", "application/json").build()
        http.newCall(req).execute().use { r ->
            val text = r.body?.string() ?: ""
            if (!r.isSuccessful) throw ApiException("HTTP ${r.code}")
            return text
        }
    }

    fun search(query: String, near: LL?): List<PlaceHit> {
        var err: Exception? = null
        try {
            val hits = photon(query, near)
            if (hits.isNotEmpty()) return hits
        } catch (e: Exception) { err = e }
        try {
            return nominatim(query, near)
        } catch (e: Exception) {
            throw ApiException((err ?: e).message ?: e.message ?: "loi mang")
        }
    }

    private fun photon(query: String, near: LL?): List<PlaceHit> {
        val b = "https://photon.komoot.io/api/".toHttpUrl().newBuilder().addQueryParameter("q", query).addQueryParameter("limit", "8")
        if (near != null) {
            b.addQueryParameter("lat", near.lat.toString()).addQueryParameter("lon", near.lon.toString())
        }
        val arr = JSONObject(get(b.build())).optJSONArray("features") ?: JSONArray()
        val out = ArrayList<PlaceHit>()
        for (i in 0 until arr.length()) {
            val f = arr.getJSONObject(i)
            val coord = f.optJSONObject("geometry")?.optJSONArray("coordinates") ?: continue
            val p = f.optJSONObject("properties") ?: continue
            val street = p.optString("street", "")
            val line = listOf(
                if (street.isNotEmpty()) (p.optString("housenumber", "") + " " + street).trim() else "",
                p.optString("district", ""), p.optString("city", ""), p.optString("state", ""),
            ).filter { it.isNotEmpty() }.distinct().joinToString(", ")
            val name = p.optString("name", "").ifEmpty { line.substringBefore(",") }
            out.add(PlaceHit(name, line, LL(coord.getDouble(1), coord.getDouble(0))))
        }
        return out
    }

    private fun nominatim(query: String, near: LL?): List<PlaceHit> {
        val b = "https://nominatim.openstreetmap.org/search".toHttpUrl().newBuilder()
            .addQueryParameter("q", query).addQueryParameter("format", "jsonv2").addQueryParameter("limit", "8")
            .addQueryParameter("accept-language", Prefs.lang.value)
        if (near != null) {
            // uu tien quanh vi tri hien tai (khung ~ 1 do), khong bat buoc
            b.addQueryParameter("viewbox", "${near.lon - 0.5},${near.lat + 0.5},${near.lon + 0.5},${near.lat - 0.5}")
        }
        val arr = JSONArray(get(b.build()))
        val out = ArrayList<PlaceHit>()
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            val disp = o.optString("display_name", "")
            val name = o.optString("name", "").ifEmpty { disp.substringBefore(",") }
            out.add(PlaceHit(name, disp, LL(o.getString("lat").toDouble(), o.getString("lon").toDouble())))
        }
        return out
    }

    /** Valhalla khong co che do "bat buoc tranh": use_highways / use_tolls = 0 chi la uu tien toi da viec tranh. */
    fun route(from: LL, to: LL, avoidHighway: Boolean, avoidToll: Boolean): RouteResult? {
        val auto = JSONObject()
        if (avoidHighway) auto.put("use_highways", 0.0)
        if (avoidToll) auto.put("use_tolls", 0.0)
        val body = JSONObject()
            .put("locations", JSONArray()
                .put(JSONObject().put("lat", from.lat).put("lon", from.lon))
                .put(JSONObject().put("lat", to.lat).put("lon", to.lon)))
            .put("costing", "auto")
            .put("costing_options", JSONObject().put("auto", auto))
            .put("directions_options", JSONObject().put("language", if (Prefs.lang.value == "en") "en-US" else "vi-VN").put("units", "kilometers"))
        val req = Request.Builder().url("https://valhalla1.openstreetmap.de/route")
            .header("User-Agent", UA)
            .post(body.toString().toRequestBody("application/json; charset=utf-8".toMediaType())).build()
        http.newCall(req).execute().use { r ->
            val text = r.body?.string() ?: ""
            if (!r.isSuccessful) {
                val m = try { JSONObject(text).optString("error", "") } catch (_: Exception) { "" }
                if (r.code == 400 && m.isNotEmpty()) return null   // vi du: khong tim duoc duong
                throw ApiException("HTTP ${r.code}${if (m.isNotEmpty()) ": $m" else ""}")
            }
            val trip = JSONObject(text).optJSONObject("trip") ?: return null
            val legs = trip.optJSONArray("legs") ?: return null
            val steps = ArrayList<StepInfo>()
            for (li in 0 until legs.length()) {
                val leg = legs.getJSONObject(li)
                val shape = decodePolyline(leg.optString("shape", ""), 1e6)
                val mans = leg.optJSONArray("maneuvers") ?: continue
                for (mi in 0 until mans.length()) {
                    val m = mans.getJSONObject(mi)
                    val a = m.optInt("begin_shape_index", 0).coerceIn(0, max0(shape.size - 1))
                    val e = m.optInt("end_shape_index", a).coerceIn(a, max0(shape.size - 1))
                    val pts = if (shape.isEmpty()) emptyList() else shape.subList(a, e + 1)
                    val names = m.optJSONArray("street_names")
                    val street = if (names != null && names.length() > 0) names.optString(0, "") else ""
                    steps.add(StepInfo(pts, m.optString("instruction", ""), "V" + m.optInt("type", 0), street))
                }
            }
            val sum = trip.optJSONObject("summary")
            return RouteResult(steps, (sum?.optDouble("length", 0.0) ?: 0.0) * 1000.0, sum?.optDouble("time", 0.0) ?: 0.0)
        }
    }

    private fun max0(v: Int) = if (v < 0) 0 else v
}

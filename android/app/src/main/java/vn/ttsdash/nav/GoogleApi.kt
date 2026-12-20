package vn.ttsdash.nav

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

class PlaceHit(val name: String, val address: String, val loc: LL)

/** Routes API + Places API (New) cua Google. Goi tu luong nen (khong goi tu luong chinh). */
object GoogleApi {
    private val http = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).build()
    private val JSON = "application/json; charset=utf-8".toMediaType()

    class ApiException(msg: String) : Exception(msg)

    private fun errText(code: Int, body: String): String {
        val m = try { JSONObject(body).optJSONObject("error")?.optString("message", "") ?: "" } catch (_: Exception) { "" }
        return "HTTP $code${if (m.isNotEmpty()) ": $m" else ""}"
    }

    fun search(query: String, near: LL?): List<PlaceHit> {
        val key = Prefs.apiKey
        if (key.isEmpty()) throw ApiException(L("Thiếu khóa API Google Maps. Xem Cài đặt."))
        val body = JSONObject().put("textQuery", query).put("languageCode", Prefs.lang.value).put("maxResultCount", 8)
        if (near != null) {
            body.put("locationBias", JSONObject().put("circle", JSONObject()
                .put("center", JSONObject().put("latitude", near.lat).put("longitude", near.lon))
                .put("radius", 30000.0)))
        }
        val req = Request.Builder().url("https://places.googleapis.com/v1/places:searchText")
            .header("X-Goog-Api-Key", key)
            .header("X-Goog-FieldMask", "places.displayName,places.formattedAddress,places.location")
            .post(body.toString().toRequestBody(JSON)).build()
        http.newCall(req).execute().use { r ->
            val text = r.body?.string() ?: ""
            if (!r.isSuccessful) throw ApiException(errText(r.code, text))
            val arr = JSONObject(text).optJSONArray("places") ?: JSONArray()
            val out = ArrayList<PlaceHit>()
            for (i in 0 until arr.length()) {
                val p = arr.getJSONObject(i)
                val loc = p.optJSONObject("location") ?: continue
                out.add(PlaceHit(
                    p.optJSONObject("displayName")?.optString("text", "") ?: "",
                    p.optString("formattedAddress", ""),
                    LL(loc.getDouble("latitude"), loc.getDouble("longitude")),
                ))
            }
            return out
        }
    }

    /** Tinh duong. Tra ve null neu khong co tuyen (vi du khi yeu cau tranh cao toc / thu phi ma khong co duong). */
    fun route(from: LL, to: LL, avoidHighway: Boolean, avoidToll: Boolean): RouteResult? {
        val key = Prefs.apiKey
        if (key.isEmpty()) throw ApiException(L("Thiếu khóa API Google Maps. Xem Cài đặt."))
        fun wp(p: LL) = JSONObject().put("location", JSONObject().put("latLng",
            JSONObject().put("latitude", p.lat).put("longitude", p.lon)))
        val body = JSONObject()
            .put("origin", wp(from)).put("destination", wp(to))
            .put("travelMode", "DRIVE")
            .put("routingPreference", "TRAFFIC_AWARE")
            .put("languageCode", Prefs.lang.value).put("units", "METRIC")
        if (avoidHighway || avoidToll) {
            body.put("routeModifiers", JSONObject().put("avoidHighways", avoidHighway).put("avoidTolls", avoidToll))
        }
        val mask = "routes.distanceMeters,routes.duration,routes.legs.steps.polyline.encodedPolyline," +
            "routes.legs.steps.navigationInstruction,routes.legs.steps.distanceMeters"
        val req = Request.Builder().url("https://routes.googleapis.com/directions/v2:computeRoutes")
            .header("X-Goog-Api-Key", key).header("X-Goog-FieldMask", mask)
            .post(body.toString().toRequestBody(JSON)).build()
        http.newCall(req).execute().use { r ->
            val text = r.body?.string() ?: ""
            if (!r.isSuccessful) throw ApiException(errText(r.code, text))
            val routes = JSONObject(text).optJSONArray("routes")
            if (routes == null || routes.length() == 0) return null
            val rt = routes.getJSONObject(0)
            val steps = ArrayList<StepInfo>()
            val legs = rt.optJSONArray("legs") ?: JSONArray()
            for (li in 0 until legs.length()) {
                val st = legs.getJSONObject(li).optJSONArray("steps") ?: continue
                for (si in 0 until st.length()) {
                    val s = st.getJSONObject(si)
                    val enc = s.optJSONObject("polyline")?.optString("encodedPolyline", "") ?: ""
                    val pts = if (enc.isEmpty()) emptyList() else decodePolyline(enc)
                    val ni = s.optJSONObject("navigationInstruction")
                    steps.add(StepInfo(pts, ni?.optString("instructions", "") ?: "", ni?.optString("maneuver", "") ?: ""))
                }
            }
            val dur = rt.optString("duration", "0s").trimEnd('s').toDoubleOrNull() ?: 0.0
            return RouteResult(steps, rt.optDouble("distanceMeters", 0.0), dur)
        }
    }
}

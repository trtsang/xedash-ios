package vn.ttsdash.nav

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.os.Handler
import android.os.Looper
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.util.Calendar
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/** Vi tri xe: toc do (m/s, < 0 neu chua biet), huong (do, < 0 neu chua biet). */
class Fix(val ll: LL, val speed: Double, val course: Double, val accuracy: Float)

/** Lay vi tri GPS lien tuc. */
@SuppressLint("MissingPermission")
object Tracker {
    private var client: FusedLocationProviderClient? = null
    private var started = false
    private val _last = MutableStateFlow<Fix?>(null)
    val last: StateFlow<Fix?> get() = _last

    private val cb = object : LocationCallback() {
        override fun onLocationResult(r: LocationResult) {
            val l = r.lastLocation ?: return
            val f = toFix(l)
            _last.value = f
            NavEngine.ingestReal(f)
        }
    }

    private fun toFix(l: Location) = Fix(
        LL(l.latitude, l.longitude),
        if (l.hasSpeed()) l.speed.toDouble() else -1.0,
        if (l.hasBearing() && l.hasSpeed() && l.speed > 0.5f) l.bearing.toDouble() else -1.0,
        if (l.hasAccuracy()) l.accuracy else 50f,
    )

    fun start(ctx: Context) {
        if (started) return
        try {
            val c = LocationServices.getFusedLocationProviderClient(ctx.applicationContext)
            client = c
            val req = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L)
                .setMinUpdateIntervalMillis(500L).build()
            c.requestLocationUpdates(req, cb, Looper.getMainLooper())
            c.lastLocation.addOnSuccessListener { l -> if (l != null && _last.value == null) _last.value = toFix(l) }
            started = true
        } catch (e: SecurityException) {
            AppLog.add("LOI", "Chua co quyen vi tri")
        }
    }

    fun stop() {
        client?.removeLocationUpdates(cb)
        started = false
    }
}

/** Bo nao dan duong: giu tuyen, theo doi vi tri, tinh goi du lieu, gui qua BLE, mo phong. */
object NavEngine {
    private val main = Handler(Looper.getMainLooper())

    val destination = MutableStateFlow<PlaceHit?>(null)
    val plan = MutableStateFlow<RoutePlan?>(null)
    val packet = MutableStateFlow<NavPacket?>(null)
    val isNavigating = MutableStateFlow(false)
    val simulate = MutableStateFlow(false)
    val message = MutableStateFlow("")
    val busyRoute = MutableStateFlow(false)
    val offRoute = MutableStateFlow(false)
    val current = MutableStateFlow<LL?>(null)
    val heading = MutableStateFlow(0.0)
    val speedKmh = MutableStateFlow(0.0)
    val alongM = MutableStateFlow(0.0)

    private val side = SideRoadStore()
    private var hint = 0
    private var offRouteSince = 0L
    private var rerouting = false
    private var lastRerouteAt = 0L
    private var mapHeading = 0.0
    private var headingKnown = false
    private var mapData: ByteArray? = null
    private var sideData: List<ByteArray> = emptyList()
    private var lastNavSend = 0L
    private var lastReal: Fix? = null
    private var lastRealAt = 0L
    private var simDist = 0.0
    private var sentCount = 0
    val sentTotal: Int get() = sentCount
    private val mapHz = 10.0

    private val sendTick = object : Runnable {
        override fun run() {
            if (!isNavigating.value) return
            tickSend()
            main.postDelayed(this, (1000.0 / mapHz).toLong())
        }
    }
    private val simTick = object : Runnable {
        override fun run() {
            if (!isNavigating.value || !simulate.value) return
            tickSim()
            main.postDelayed(this, 100)
        }
    }

    // ---- Tinh tuyen ----

    fun setDestination(p: PlaceHit?) { destination.value = p }

    fun computeRoute(from: LL?) {
        val dest = destination.value ?: return
        if (from == null) { message.value = L("Chưa có vị trí GPS. Đợi một chút rồi thử lại."); return }
        message.value = L("Đang tính đường...")
        busyRoute.value = true
        val bike = Prefs.avoidCarOnly
        val av = Prefs.avoidHighway
        val at = Prefs.avoidToll
        Thread {
            var note = ""
            var result: RouteResult? = null
            var err: String? = null
            try {
                if (bike) {
                    result = OsmApi.bikeRoute(from, dest.loc, at)
                    if (result != null && result.steps.isEmpty()) result = null
                    note = when {
                        result == null -> L("Không có đường nào tránh hết đoạn cấm xe máy, đang dùng đường cho ô tô. Hãy để ý biển cấm.")
                        result.hasMotorway -> L("Đường này vẫn còn đoạn cao tốc vì không tìm được đường tránh. Hãy để ý biển cấm xe máy.")
                        else -> ""
                    }
                } else if (av || at) {
                    result = OsmApi.route(from, dest.loc, av, at)
                    if (result == null || result.steps.isEmpty()) {
                        note = L("Không có đường tránh được cao tốc / trạm thu phí, đang dùng đường thường.")
                        result = null
                    }
                }
                if (result == null) {
                    if (bike) Thread.sleep(1100)
                    result = OsmApi.route(from, dest.loc, bike, false)
                }
            } catch (e: Exception) {
                err = e.message ?: e.javaClass.simpleName
            }
            val res = result
            val newPlan = if (res != null && res.steps.isNotEmpty()) RoutePlan(res, dest.name.ifEmpty { L("Đích") }) else null
            main.post {
                busyRoute.value = false
                if (err != null) { message.value = Lf("Lỗi tính đường: %s", err); return@post }
                if (newPlan == null || newPlan.coords.size < 2) { message.value = L("Không tìm thấy đường đi."); return@post }
                plan.value = newPlan
                hint = 0
                message.value = note
                AppLog.add("TUYEN", "${newPlan.total.toInt()} m, ${(newPlan.travelTime / 60).toInt()} phut, ${newPlan.maneuvers.size} cho re")
                side.ensureLoaded(from)
                for ((i, m) in newPlan.maneuvers.withIndex().take(40)) {
                    AppLog.add("TUYEN", "#${i + 1} +${m.along.toInt()} m \"${m.raw}\" -> ${m.turn.name} | ${m.street}")
                }
            }
        }.start()
    }

    // ---- Bat dau / dung ----

    fun start() {
        if (plan.value == null) return
        isNavigating.value = true
        offRoute.value = false
        offRouteSince = 0
        hint = 0
        headingKnown = false
        mapData = null
        sideData = emptyList()
        lastNavSend = 0
        main.removeCallbacks(sendTick); main.removeCallbacks(simTick)
        main.post(sendTick)
        if (simulate.value) {
            simDist = 0.0
            main.post(simTick)
        }
        AppLog.add("NAV", if (simulate.value) "Bat dau dan duong (mo phong)" else "Bat dau dan duong")
    }

    fun stop() {
        if (isNavigating.value) AppLog.add("NAV", "Dung dan duong")
        isNavigating.value = false
        main.removeCallbacks(sendTick); main.removeCallbacks(simTick)
        packet.value = null
        offRoute.value = false
        Link.sendNav(NavPacket.clearPacket())
    }

    fun clearRoute() {
        stop()
        plan.value = null
        destination.value = null
        message.value = ""
    }

    // ---- Vi tri ----

    fun ingestReal(f: Fix) {
        main.post {
            if (isNavigating.value && simulate.value) return@post
            lastReal = f
            lastRealAt = System.currentTimeMillis()
            if (!isNavigating.value && f.accuracy < 100) side.ensureLoaded(f.ll)
            ingest(f)
        }
    }

    private fun predictFromLastFix() {
        val r = lastReal ?: return
        if (r.speed <= 1.0 || r.course < 0) return
        val dt = min(3.0, (System.currentTimeMillis() - lastRealAt) / 1000.0)
        if (dt <= 0.15) return
        val d = r.speed * dt
        val rad = r.course * PI / 180
        val lat = r.ll.lat + d * cos(rad) / 110_540.0
        val lon = r.ll.lon + d * sin(rad) / (111_320.0 * cos(r.ll.lat * PI / 180))
        ingest(Fix(LL(lat, lon), r.speed, r.course, r.accuracy))
    }

    private fun tickSim() {
        val p = plan.value ?: return
        val v = Prefs.simSpeedKmh / 3.6
        simDist += v * 0.1
        if (simDist >= p.total) simDist = p.total
        val (c, brg) = p.coordinate(simDist)
        ingest(Fix(c, v, brg, 5f))
        if (simDist >= p.total) message.value = L("Mô phỏng đã đến nơi.")
    }

    private fun ingest(f: Fix) {
        current.value = f.ll
        speedKmh.value = max(0.0, f.speed) * 3.6
        if (f.course >= 0) heading.value = f.course
        val p = plan.value
        if (!isNavigating.value || p == null) return

        val prog = p.progress(f.ll, hint)
        hint = prog.segment
        alongM.value = prog.along
        val pk = p.packet(prog.along)
        packet.value = pk
        updateMap(p, f, prog, pk)

        if (prog.offset > 60 && !simulate.value) {
            offRoute.value = true
            val now = System.currentTimeMillis()
            if (offRouteSince == 0L) offRouteSince = now
            if (now - offRouteSince > 4000 && !rerouting && now - lastRerouteAt > 10_000) {
                rerouting = true
                lastRerouteAt = now
                AppLog.add("NAV", "Lech tuyen ${prog.offset.toInt()} m, tinh lai duong")
                message.value = L("Lệch tuyến, đang tính lại...")
                computeRoute(f.ll)
                main.postDelayed({ rerouting = false; offRouteSince = 0; offRoute.value = false }, 3000)
            }
        } else {
            offRoute.value = false
            offRouteSince = 0
        }
    }

    private fun updateMap(p: RoutePlan, f: Fix, prog: Progress, pk: NavPacket) {
        if (f.course >= 0 && f.speed > 1.5) {
            mapHeading = f.course
            headingKnown = true
        } else if (!headingKnown && prog.segment + 1 < p.coords.size) {
            mapHeading = Geo.bearing(p.coords[prog.segment], p.coords[prog.segment + 1])
        }
        val kmh = max(0.0, f.speed) * 3.6
        val base = if (kmh < 15) 45.0 else if (kmh < 30) 65.0 else if (kmh < 50) 100.0 else 160.0
        var range = base
        val dTurn = pk.distanceToTurn.toDouble()
        if (dTurn > range && dTurn < base * 1.8) range = min(dTurn * 1.15, base * 1.8)
        val budget = min(40, max(4, (Link.maxWrite - 6) / 4))
        val md = p.mapData(f.ll, mapHeading, prog.along, range, budget)
        md.heading = mapHeading.roundToInt()
        md.speedKmh = if (f.speed >= 0) kmh.roundToInt() else 0xFFFF
        val arr = Calendar.getInstance().apply { add(Calendar.MINUTE, pk.etaMinutes) }
        md.arrivalMinutes = arr.get(Calendar.HOUR_OF_DAY) * 60 + arr.get(Calendar.MINUTE)
        mapData = if (md.points.size >= 2) md.encode() else null

        side.ensureLoaded(f.ll)
        sideData = side.packets(f.ll, mapHeading, range, Link.maxWrite)
    }

    // ---- Gui ----

    private fun tickSend() {
        if (!simulate.value) predictFromLastFix()
        val now = System.currentTimeMillis()
        val pk = packet.value
        if (now - lastNavSend >= 500 && pk != null) {
            lastNavSend = now
            Link.sendNav(pk.encode())
            sentCount++
        }
        val m = mapData
        if (m != null) {
            if (Link.hasBacklog) return   // nghen: bo khung nay, khung sau moi hon
            Link.sendNav(m)
            for (d in sideData) Link.sendNav(d)
        }
    }

    /** Khi board vua ket noi lai giua luc dang dan duong: gui ngay. */
    fun onBoardReady() {
        lastNavSend = 0
    }
}

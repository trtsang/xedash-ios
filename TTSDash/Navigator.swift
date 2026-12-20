import CoreLocation
import Foundation
import UIKit
import MapKit

/// Bo nao dan duong: giu tuyen, theo doi vi tri, tinh goi du lieu, gui moi giay, mo phong.
final class Navigator: ObservableObject {
    @Published var destination: MKMapItem?
    @Published var plan: RoutePlan?
    @Published var packet: NavPacket?
    @Published var lastSent: Data?
    @Published var sentCount = 0
    @Published var isNavigating = false
    @Published var simulate = false
    @Published var message = ""
    @Published var offRoute = false
    @Published var currentCoord: CLLocationCoordinate2D?
    @Published var currentHeading: Double = 0
    @Published var currentSpeedKmh: Double = 0
    @Published var followTick = 0
    @Published var mapPointCount = 0
    @Published var sideRoadCount = 0
    @Published var sideStatus = ""
    @Published var osmRoads: [[CLLocationCoordinate2D]] = []
    @Published var osmWaters: [[CLLocationCoordinate2D]] = []

    /// Noi nhan goi du lieu (Phan 2 se noi vao Bluetooth).
    var onSend: ((Data) -> Void)?
    /// Duong truyen dang nghen (con goi cho gui): bo qua khung ban do nay, khung sau se moi hon.
    var isBusy: () -> Bool = { false }
    private var lastNavSend = Date.distantPast
    private var skipped = 0
    /// So byte toi da cho mot lan ghi BLE (de gioi han so diem ban do).
    var maxWriteProvider: () -> Int = { 100 }

    private var hint = 0
    private var offRouteSince: Date?
    private var rerouting = false
    private var lastRerouteAt = Date.distantPast
    private var lastLocation: CLLocation?
    private var mapHeading = 0.0
    private var headingKnown = false
    private var mapData: Data?
    private var sideData: [Data] = []
    private let sideStore = SideRoadStore()
    private var sendTimer: Timer?
    private var simTimer: Timer?
    private var simDist = 0.0
    private var simSpeed: Double { DevSettings.shared.simSpeedKmh / 3.6 }   // Dev mode chinh duoc
    private var sendCounter = 0
    private var osmGen = -1
    private var lastReal: CLLocation?
    private var lastRealAt = Date.distantPast
    private var lastFollow = Date.distantPast
    private var lastRangeSent = 0

    // MARK: Tinh tuyen

    @MainActor
    func computeRoute(from start: CLLocationCoordinate2D?) async {
        guard let dest = destination else { return }
        guard let start = start else {
            message = L("Chưa có vị trí GPS. Đợi một chút rồi thử lại.")
            return
        }
        message = L("Đang tính đường...")
        AppLog.shared.add("TUYEN", "Bắt đầu tính đường tới \"\(dest.name ?? "?")\" (cách \(safeInt(Geo.distance(start, dest.placemark.coordinate) / 1000)) km đường chim bay)")
        let ud = UserDefaults.standard
        let avoidHighway = ud.bool(forKey: "avoidHighway")
        let avoidToll = ud.bool(forKey: "avoidToll")
        func makeRequest(avoid: Bool) -> MKDirections.Request {
            let r = MKDirections.Request()
            r.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
            r.destination = dest
            r.transportType = .automobile
            if avoid {
                r.highwayPreference = avoidHighway ? .avoid : .any
                r.tollPreference = avoidToll ? .avoid : .any
            }
            return r
        }
        let wantAvoid = avoidHighway || avoidToll
        do {
            var found: MKDirections.Response?
            var note = ""
            if wantAvoid {
                AppLog.shared.add("TUYEN", "Tránh: cao tốc=\(avoidHighway), trạm thu phí=\(avoidToll)")
                found = try? await MKDirections(request: makeRequest(avoid: true)).calculate()
                if found?.routes.first == nil {   // khong co duong nao tranh duoc: tinh lai binh thuong va bao cho nguoi dung
                    note = L("Không có đường tránh được cao tốc / trạm thu phí, đang dùng đường thường.")
                    AppLog.shared.add("TUYEN", note)
                    found = nil
                }
            }
            if found == nil { found = try await MKDirections(request: makeRequest(avoid: false)).calculate() }
            guard let route = found?.routes.first else {
                message = L("Không tìm thấy đường đi.")
                return
            }
            AppLog.shared.add("TUYEN", "MapKit trả về tuyến \(safeInt(route.distance / 1000)) km, \(route.steps.count) bước, \(route.polyline.pointCount) điểm")
            let newPlan = RoutePlan(route: route, destinationName: dest.name ?? "Dich")
            AppLog.shared.add("TUYEN", "Đã xử lý tuyến: \(newPlan.coords.count) điểm, \(newPlan.maneuvers.count) chỗ rẽ")
            plan = newPlan
            hint = 0
            message = note
            let log = AppLog.shared
            log.add("TUYEN", "Tới \"\(dest.name ?? "?")\": \(safeInt(newPlan.total)) m, \(safeInt(newPlan.travelTime / 60)) phút, \(newPlan.maneuvers.count) chỗ rẽ")
            sideStore.ensureLoaded(near: start)   // tai truoc duong nhanh / ho nuoc quanh diem xuat phat
            for (i, m) in newPlan.maneuvers.enumerated().prefix(40) {
                log.add("TUYEN", "#\(i + 1) +\(safeInt(m.along)) m  \"\(m.raw)\" → \(m.turn.label) | tên đường: \(m.street.isEmpty ? "(trống)" : m.street)")
            }
        } catch {
            message = Lf("Lỗi tính đường: %@", error.localizedDescription)
        }
    }

    // MARK: Bat dau / dung

    func start() {
        guard plan != nil else { return }
        isNavigating = true
        UIApplication.shared.isIdleTimerDisabled = DevSettings.shared.keepAwake
        sendCounter = 0
        AppLog.shared.add("NAV", simulate ? "Bắt đầu dẫn đường (mô phỏng \(Int(DevSettings.shared.simSpeedKmh)) km/h)" : "Bắt đầu dẫn đường")
        offRoute = false
        offRouteSince = nil
        hint = 0
        headingKnown = false
        mapData = nil
        sideData = []
        stopTimers()
        let hz = max(4, min(20, DevSettings.shared.mapHz))
        lastNavSend = .distantPast
        sendTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / hz, repeats: true) { [weak self] _ in
            self?.tickSend()
        }
        RunLoop.main.add(sendTimer!, forMode: .common)
        if simulate {
            simDist = 0
            simTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.tickSim()
            }
        }
    }

    func stop() {
        if isNavigating { AppLog.shared.add("NAV", "Dừng dẫn đường") }
        isNavigating = false
        UIApplication.shared.isIdleTimerDisabled = false
        stopTimers()
        packet = nil
        offRoute = false
        let clear = NavPacket.clearPacket()
        lastSent = clear
        onSend?(clear)
    }

    func clearRoute() {
        stop()
        plan = nil
        destination = nil
        message = ""
    }

    private func stopTimers() {
        sendTimer?.invalidate(); sendTimer = nil
        simTimer?.invalidate(); simTimer = nil
    }

    // MARK: Vi tri

    func ingestReal(_ loc: CLLocation) {
        guard !(isNavigating && simulate) else { return }
        lastReal = loc
        lastRealAt = Date()
        if !isNavigating, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 100 {
            sideStore.ensureLoaded(near: loc.coordinate)   // tai truoc duong/ho quanh cho dang dung ngay khi mo app
        }
        ingest(loc)
    }

    /// GPS chi cap nhat ~1 lan/giay: giua hai lan, suy ra vi tri tu toc do va huong de ban do muot (4 lan/giay).
    private func predictFromLastFix() {
        guard let r = lastReal, r.speed > 1.0, r.course >= 0 else { return }
        let dt = min(3.0, Date().timeIntervalSince(lastRealAt))
        guard dt > 0.15 else { return }
        let d = r.speed * dt
        let rad = r.course * .pi / 180
        let lat = r.coordinate.latitude + d * cos(rad) / 110_540.0
        let lon = r.coordinate.longitude + d * sin(rad) / (111_320.0 * cos(r.coordinate.latitude * .pi / 180))
        ingest(CLLocation(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), altitude: r.altitude,
                          horizontalAccuracy: r.horizontalAccuracy, verticalAccuracy: 5,
                          course: r.course, speed: r.speed, timestamp: Date()))
    }

    private func tickSim() {
        guard let plan = plan else { return }
        simDist += simSpeed * 0.2
        if simDist >= plan.total {
            simDist = plan.total
        }
        let (c, brg) = plan.coordinate(atDistance: simDist)
        let loc = CLLocation(coordinate: c, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                             course: brg, speed: simSpeed, timestamp: Date())
        ingest(loc)
        if simDist >= plan.total { message = L("Mô phỏng đã đến nơi.") }
    }

    private func ingest(_ loc: CLLocation) {
        lastLocation = loc
        currentCoord = loc.coordinate
        currentSpeedKmh = max(0, loc.speed) * 3.6
        if loc.course >= 0 { currentHeading = loc.course }
        if Date().timeIntervalSince(lastFollow) > 0.5 { lastFollow = Date(); followTick += 1 }
        guard isNavigating, let plan = plan else { return }

        let p = plan.progress(of: loc.coordinate, hint: hint)
        hint = p.segment
        packet = plan.packet(along: p.along)
        updateMap(plan: plan, loc: loc, progress: p)

        // Lech tuyen > 60 m lien tuc > 4 s thi tinh lai (khong ap dung khi mo phong).
        if p.offset > 60 && !simulate {
            offRoute = true
            if offRouteSince == nil { offRouteSince = Date() }
            if let since = offRouteSince, Date().timeIntervalSince(since) > 4,
               !rerouting, Date().timeIntervalSince(lastRerouteAt) > 10 {
                rerouting = true
                lastRerouteAt = Date()
                AppLog.shared.add("NAV", "Lệch tuyến \(safeInt(p.offset)) m, tính lại đường")
                let from = loc.coordinate
                Task { @MainActor in
                    await self.computeRoute(from: from)
                    self.rerouting = false
                    self.offRouteSince = nil
                    self.offRoute = false
                }
            }
        } else {
            offRoute = false
            offRouteSince = nil
        }
    }

    private func updateMap(plan: RoutePlan, loc: CLLocation, progress p: Progress) {
        if loc.course >= 0 && loc.speed > 1.5 {
            mapHeading = loc.course
            headingKnown = true
        } else if !headingKnown, p.segment + 1 < plan.coords.count {
            mapHeading = Geo.bearing(plan.coords[p.segment], plan.coords[p.segment + 1])
        }
        let kmh = max(0, loc.speed) * 3.6
        let base: Double = kmh < 15 ? 45 : (kmh < 30 ? 65 : (kmh < 50 ? 100 : 160))
        var range = base
        let dTurn = Double(packet?.distanceToTurn ?? 0)
        // Phong to tu dong: cho re o xa thi giu muc zoom co ban; gan toi thi thu xa dan de thay cho re, toi da 2.2 lan
        if dTurn > range && dTurn < base * 1.8 { range = min(dTurn * 1.15, base * 1.8) }
        let budget = min(app40, max(4, (maxWriteProvider() - 6) / 4))
        var md = plan.mapData(at: loc.coordinate, heading: mapHeading, along: p.along,
                              range: range, maxPoints: budget)
        md.heading = safeInt(mapHeading.rounded())
        md.speedKmh = loc.speed >= 0 ? safeInt(kmh.rounded()) : 0xFFFF  // toc do am = GPS chua biet
        lastRangeSent = safeInt(range)
        if let eta = packet?.etaMinutes {
            let arr = Date().addingTimeInterval(Double(eta) * 60)
            let c = Calendar.current.dateComponents([.hour, .minute], from: arr)
            md.arrivalMinutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        mapData = md.points.count >= 2 ? md.encode() : nil
        if mapPointCount != md.points.count { mapPointCount = md.points.count }

        // Duong nhanh (OpenStreetMap): tai nen, khong chan; co du lieu thi gui kem moi giay
        sideStore.ensureLoaded(near: loc.coordinate)
        sideData = sideStore.packets(at: loc.coordinate, heading: mapHeading, range: range, maxWrite: maxWriteProvider())
        if sideRoadCount != sideStore.count { sideRoadCount = sideStore.count }
        if DevSettings.shared.showOSM && osmGen != sideStore.generation {
            osmGen = sideStore.generation
            let sn = sideStore.snapshot()
            osmRoads = sn.roads
            osmWaters = sn.waters
        }
        if sideStatus != sideStore.lastError { sideStatus = sideStore.lastError }
    }

    private let app40 = 40

    // MARK: Gui

    private func tickSend() {
        guard isNavigating else { return }
        if !simulate { predictFromLastFix() }
        sendCounter += 1
        // Goi chi duong 0x01 moi 0.5 s; ban do + duong nhanh + ho nuoc moi khung (mapHz lan/giay)
        let now = Date()
        if now.timeIntervalSince(lastNavSend) >= 0.5, let pk = packet {
            lastNavSend = now
            let d = pk.encode()
            lastSent = d
            sentCount += 1
            onSend?(d)
            if sentCount % 10 == 1 {
                AppLog.shared.add("NAV", "gửi #\(sentCount): \(pk.turn.label) \(pk.distanceToTurn) m, tốc độ \(safeInt(currentSpeedKmh)) km/h, bản đồ \(mapPointCount) điểm, phạm vi \(lastRangeSent) m, \(sideData.count) gói đường/hồ, bỏ \(skipped) khung nghẽn")
            }
        }
        if let m = mapData {
            if isBusy() { skipped += 1; return }   // thich ung: nghen thi bo khung, khung sau moi hon
            onSend?(m)
            for d in sideData { onSend?(d) }
        }
    }
}

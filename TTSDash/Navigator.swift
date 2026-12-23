import CoreLocation
import Foundation
import UIKit
import MapKit

/// Chuyen di dang dan duong, luu ra may de neu iOS tat app giua chuyen (het RAM...) thi lan mo sau dan duong tiep.
enum TripStore {
    struct Trip { let name: String; let lat: Double; let lon: Double; let at: Double }
    private static var d: UserDefaults { UserDefaults.standard }

    static func save(name: String, coord: CLLocationCoordinate2D) {
        d.set(name, forKey: "trip.name")
        d.set(coord.latitude, forKey: "trip.lat")
        d.set(coord.longitude, forKey: "trip.lon")
        d.set(Date().timeIntervalSince1970, forKey: "trip.at")
        d.set(true, forKey: "trip.active")
    }
    /// Danh dau "app van song luc nay" (de biet chuyen di con moi hay da cu).
    static func touch() { if d.bool(forKey: "trip.active") { d.set(Date().timeIntervalSince1970, forKey: "trip.at") } }
    static func clear() { d.set(false, forKey: "trip.active"); d.set(0, forKey: "trip.resumes") }
    /// So lan khoi phuc lien tiep ma chua chay on dinh duoc 2 phut (chan vong lap sap -> mo lai -> sap).
    static var resumes: Int {
        get { d.integer(forKey: "trip.resumes") }
        set { d.set(newValue, forKey: "trip.resumes") }
    }
    static func load() -> Trip? {
        guard d.bool(forKey: "trip.active") else { return nil }
        let lat = d.double(forKey: "trip.lat"), lon = d.double(forKey: "trip.lon")
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180, !(lat == 0 && lon == 0) else { return nil }
        return Trip(name: d.string(forKey: "trip.name") ?? "", lat: lat, lon: lon, at: d.double(forKey: "trip.at"))
    }
}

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
    /// Goi khi dan duong ket thuc (de tat GPS neu luc do app dang chay nen, khong ton pin vo ich).
    var onStarted: (() -> Void)?
    var onStopped: (() -> Void)?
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
    // Duong nhanh: chon loc ton cong chi ~1 lan/giay (luong nen), moi khung chi chieu ket qua sang vi tri hien tai
    private var selection: SideSelection?
    private var selecting = false
    private let selectQueue = DispatchQueue(label: "ttsdash.side.select", qos: .utility)
    private var inBackground = false
    // Giao thuc 2 (board v0.16+): tap duong nhanh / ho gui THUA (vai giay mot lan, he truc xe luc neo); moi khung ban do chi kem phep
    // bien doi (dich + xoay) de board tu dua tap ve vi tri xe hien tai. Giam luong Bluetooth ~10-20 lan so voi gui lai moi khung.
    /// Phien ban giao thuc ban do board dang dung (1 = gui duong nhanh moi khung, 2 = tap thua). Do noi khac cung cap.
    var protoProvider: () -> Int = { 1 }
    var dropEpochProvider: () -> Int = { 0 }     // so lan hang doi Bluetooth bi bo bot (doi -> gui lai tap duong nhanh)
    private var seenDropEpoch = 0
    private var sentSel: SideSelection?          // tap da dua cho board (giao thuc 2)
    private var sentId = 0                       // ma tap (0...31) cua sentSel
    private var nextId = 0
    private var sentAt = Date.distantPast
    private var lastProto = 1
    private var selSerial = 0
    private var mapPose: (c: CLLocationCoordinate2D, heading: Double)?   // tu the xe luc dung goi ban do mapData
    /// Thong ke de ghi nhat ky chan doan moi 30 giay (xem heartbeat())
    private struct Diag {
        var ticks = 0
        var tickGapMaxMs = 0
        var lastTick = Date.distantPast
        var framesSent = 0
        var framesSkipped = 0
        var gpsFixes = 0
        var gpsGapMaxMs = 0
        var selects = 0
        var selectMsMax = 0
        var gpsKicks = 0
        var setsSent = 0
        var setBytes = 0
    }
    private var diag = Diag()
    /// Thong ke them (Bluetooth...) do noi khac cung cap, ghi cung nhat ky.
    var extraStats: () -> String = { "" }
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
    // Gia tri "song" cap nhat 10 lan/giay; chi dua len giao dien (@Published) 2 lan/giay de SwiftUI khong phai ve lai
    // ca ban do 10 lan/giay (truoc day: giat, nong may, an RAM).
    private var liveCoord: CLLocationCoordinate2D?
    private var liveHeading = 0.0
    private var liveSpeed = 0.0
    private var livePacket: NavPacket?
    private var lastUIPublish = Date.distantPast
    private var lastFollowCoord: CLLocationCoordinate2D?
    private var lastFollowHeading = 0.0
    private var privateSent = 0
    private var lastAlive = Date.distantPast
    private var navStartedAt = Date.distantPast
    private var resumeDone = false
    private var arrivedHandled = false
    private var resumeAttempts = 0
    private var lastResumeAt = Date.distantPast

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
        privateSent = 0
        sentCount = 0
        AppLog.shared.add("NAV", simulate ? "Bắt đầu dẫn đường (mô phỏng \(Int(DevSettings.shared.simSpeedKmh)) km/h)" : "Bắt đầu dẫn đường")
        navStartedAt = Date()
        lastAlive = Date()
        lastFollowCoord = nil
        arrivedHandled = false
        if !simulate, let d = destination { TripStore.save(name: d.name ?? "", coord: d.placemark.coordinate) }
        offRoute = false
        offRouteSince = nil
        hint = 0
        headingKnown = false
        mapData = nil
        sideData = []
        selection = nil
        sentSel = nil
        mapPose = nil
        diag = Diag()
        stopTimers()
        lastNavSend = .distantPast
        restartSendTimer()
        if simulate {
            simDist = 0
            simTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.tickSim()
            }
        }
        onStarted?()   // LocationService: bat GPS chinh xac cao + chay nen cho den khi dung dan duong
    }

    func stop() {
        if isNavigating { AppLog.shared.add("NAV", "Dừng dẫn đường") }
        isNavigating = false
        UIApplication.shared.isIdleTimerDisabled = false
        stopTimers()
        TripStore.clear()
        livePacket = nil
        packet = nil
        offRoute = false
        let clear = NavPacket.clearPacket()
        lastSent = clear
        onSend?(clear)
        onStopped?()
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

    /// Tan so gui hieu dung: Dev mode chinh (mac dinh 10 lan/giay); o nen ha xuong toi da 6 (iOS cat bot CPU + Bluetooth cua app nen,
    /// va nguoi dung chi nhin board).
    private func effectiveHz() -> Double {
        let hz = max(4, min(20, DevSettings.shared.mapHz))
        return inBackground ? min(hz, 6) : hz
    }

    private func restartSendTimer() {
        sendTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / effectiveHz(), repeats: true) { [weak self] _ in
            self?.tickSend()
        }
        RunLoop.main.add(t, forMode: .common)
        sendTimer = t
    }

    /// App xuong nen / len lai.
    func setBackground(_ bg: Bool) {
        guard inBackground != bg else { return }
        inBackground = bg
        if isNavigating {
            restartSendTimer()
            AppLog.shared.add("NEN", bg ? "Xuống nền: gửi \(String(format: "%.0f", effectiveHz())) khung/giây" : "Mở lại app: gửi \(String(format: "%.0f", effectiveHz())) khung/giây")
        }
    }

    // MARK: Vi tri

    func ingestReal(_ loc: CLLocation) {
        guard !(isNavigating && simulate) else { return }
        let nowFix = Date()
        if isNavigating {
            diag.gpsFixes += 1
            if lastRealAt != .distantPast {
                let gap = Int(nowFix.timeIntervalSince(lastRealAt) * 1000)
                if gap > diag.gpsGapMaxMs { diag.gpsGapMaxMs = gap }
            }
        }
        lastReal = loc
        lastRealAt = nowFix
        if !isNavigating { tryResume(at: loc) }
        if !isNavigating, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 100 {
            sideStore.ensureLoaded(near: loc.coordinate)   // tai truoc duong/ho quanh cho dang dung ngay khi mo app
        }
        ingest(loc)
        // Du phong khi o nen: neu bo hen gio bi iOS tri hoan (> 1.5 s khong chay), moi lan GPS bao ve (~1 lan/giay) van gui chi duong
        // -> board khong bao gio mat tin hieu chi vi hen gio cua app nen bi bop.
        if isNavigating, inBackground, diag.lastTick != .distantPast, nowFix.timeIntervalSince(diag.lastTick) > 1.5 {
            diag.gpsKicks += 1
            tickSend()
        }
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
        guard isNavigating, let plan = plan else { return }
        liveCoord = loc.coordinate
        liveSpeed = max(0, loc.speed) * 3.6
        if loc.course >= 0 { liveHeading = loc.course }

        let p = plan.progress(of: loc.coordinate, hint: hint)
        hint = p.segment
        livePacket = plan.packet(along: p.along)
        if !arrivedHandled, !simulate, livePacket?.turn == .arrive {
            arrivedHandled = true
            TripStore.clear()   // da toi noi: lan mo sau dung tu dan tiep toi dich cu
            AppLog.shared.add("NAV", "Đã tới nơi, xóa chuyến đi đã lưu")
        }
        updateMap(plan: plan, loc: loc, progress: p)
        publishUI()

        // Lech tuyen > 60 m lien tuc > 4 s thi tinh lai (khong ap dung khi mo phong).
        if p.offset > 60 && !simulate {
            if !offRoute { offRoute = true }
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
            if offRoute { offRoute = false }
            offRouteSince = nil
        }
    }

    /// Dua gia tri song len giao dien, toi da 2 lan/giay va chi khi that su doi (moi lan gan @Published deu lam SwiftUI ve lai).
    private func publishUI() {
        let now = Date()
        guard now.timeIntervalSince(lastUIPublish) >= 0.5 else { return }
        lastUIPublish = now
        if let c = liveCoord, currentCoord?.latitude != c.latitude || currentCoord?.longitude != c.longitude { currentCoord = c }
        let kmh = (liveSpeed * 10).rounded() / 10
        if currentSpeedKmh != kmh { currentSpeedKmh = kmh }
        if currentHeading != liveHeading { currentHeading = liveHeading }
        if packet != livePacket { packet = livePacket }
        // Camera ban do: toi da 1 lan/giay, va chi khi xe da di > 4 m hoac quay > 6 do (dung yen thi ban do khong phai ve lai)
        if let c = liveCoord, now.timeIntervalSince(lastFollow) >= 1.0 {
            let moved = lastFollowCoord.map { Geo.distance($0, c) } ?? Double.infinity
            let turned = abs(Geo.angleDelta(from: lastFollowHeading, to: liveHeading))
            if moved > 4 || turned > 6 {
                lastFollow = now
                lastFollowCoord = c
                lastFollowHeading = liveHeading
                followTick += 1
            }
        }
    }

    // MARK: Khoi phuc chuyen di sau khi iOS tat app

    /// App bi iOS tat giua chuyen (het RAM...) roi duoc mo lai: tinh lai tuyen toi dich da luu va dan duong tiep.
    private func tryResume(at loc: CLLocation) {
        guard !resumeDone, !isNavigating, !rerouting, plan == nil, destination == nil else { return }
        guard let trip = TripStore.load() else { resumeDone = true; return }
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 200,
              resumeAttempts < 8, Date().timeIntervalSince(lastResumeAt) > 15 else { return }
        let dest = CLLocationCoordinate2D(latitude: trip.lat, longitude: trip.lon)
        let age = Date().timeIntervalSince1970 - trip.at
        if age < 0 || age > 2 * 3600 || Geo.distance(loc.coordinate, dest) < 150 || TripStore.resumes >= 3 {
            AppLog.shared.add("NAV", "Bỏ chuyến đi đã lưu (quá cũ / đã tới nơi / mở lại nhiều lần mà vẫn lỗi)")
            TripStore.clear()
            resumeDone = true
            return
        }
        resumeAttempts += 1
        lastResumeAt = Date()
        AppLog.shared.add("NAV", "Khôi phục chuyến đi tới \"\(trip.name)\" (app bị tắt giữa chuyến \(safeInt(age)) giây trước)")
        let item = MKMapItem(placemark: MKPlacemark(coordinate: dest))
        item.name = trip.name
        destination = item
        let from = loc.coordinate
        Task { @MainActor in
            await self.computeRoute(from: from)
            guard self.destination === item else { return }   // nguoi dung da tu chon dich khac
            if self.isNavigating { self.resumeDone = true; return }
            if self.plan != nil {
                self.resumeDone = true
                TripStore.resumes += 1
                self.simulate = false
                self.start()
                self.message = L("Đã khôi phục chuyến đi, đang dẫn đường tiếp.")
            } else {
                self.destination = nil   // chua tinh duoc (mat mang?): thu lai o lan GPS sau
            }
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
        let dTurn = Double(livePacket?.distanceToTurn ?? 0)
        // Phong to tu dong: cho re o xa thi giu muc zoom co ban; gan toi thi thu xa dan de thay cho re, toi da 2.2 lan
        if dTurn > range && dTurn < base * 1.8 { range = min(dTurn * 1.15, base * 1.8) }
        // Goi ban do = 6 byte dau + 4 byte / diem + 6 byte mo rong (huong, gio den, toc do) [+ 7 byte mo rong v2]
        let extra = protoProvider() >= 2 ? 19 : 12
        let budget = min(app40, max(4, (maxWriteProvider() - extra) / 4))
        var md = plan.mapData(at: loc.coordinate, heading: mapHeading, along: p.along,
                              range: range, maxPoints: budget)
        md.heading = safeInt(mapHeading.rounded())
        md.speedKmh = loc.speed >= 0 ? safeInt(kmh.rounded()) : 0xFFFF  // toc do am = GPS chua biet
        lastRangeSent = safeInt(range)
        if let eta = livePacket?.etaMinutes {
            let arr = Date().addingTimeInterval(Double(eta) * 60)
            let c = Calendar.current.dateComponents([.hour, .minute], from: arr)
            md.arrivalMinutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        mapData = md.points.count >= 2 ? md.encode() : nil
        if mapPointCount != md.points.count { mapPointCount = md.points.count }

        // Duong nhanh (OpenStreetMap): tai nen, khong chan. Chon loc (ton cong) chi lam vai giay mot lan o luong nen,
        // moi khung chi chieu ket qua da chon sang vi tri / huong hien tai (vai tram diem).
        sideStore.ensureLoaded(near: loc.coordinate)
        refreshSelection(at: loc.coordinate, heading: mapHeading, range: range)
        mapPose = (loc.coordinate, mapHeading)
        if protoProvider() >= 2 {
            sideData = []   // giao thuc 2: tap gui thua trong tickSend, khong chieu / gui moi khung
        } else if let sel = selection {
            sideData = sideStore.project(sel, at: loc.coordinate, heading: mapHeading, range: range, maxWrite: maxWriteProvider())
        } else {
            sideData = sideStore.emptyPackets(maxWrite: maxWriteProvider())
        }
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

    /// Chon lai duong nhanh khi: du lieu OSM moi, doi muc phong, xe quay > 7 do, di them > 0.28 x tam nhin (cua so chon loc
    /// chi du rong toi muc do), hoac da qua 10 giay. Chay o luong nen, khung trong luc cho van dung ket qua cu (da chieu dung vi tri).
    private func refreshSelection(at c: CLLocationCoordinate2D, heading: Double, range: Double) {
        if selecting { return }
        var need = false
        if let s = selection {
            if s.generation != sideStore.generation { need = true }
            let ratio = range / max(1, s.range)
            if ratio > 1.25 || ratio < 0.8 { need = true }
            let d = FrameDelta(anchor: s.anchor, anchorHeading: s.heading, current: c, currentHeading: heading)
            if abs(d.deg) > 7 { need = true }
            if -d.ty > 0.28 * s.range || d.ty > 0.2 * s.range || abs(d.tx) > 0.5 * s.range { need = true }
            if Date().timeIntervalSince(s.createdAt) > 10 { need = true }
        } else {
            need = true
        }
        guard need else { return }
        selecting = true
        let store = sideStore
        selectQueue.async { [weak self] in
            let t0 = Date()
            let fresh = store.select(at: c, heading: heading, range: range)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.selSerial += 1
                self.selection = fresh.withSerial(self.selSerial)
                self.selecting = false
                self.diag.selects += 1
                if ms > self.diag.selectMsMax { self.diag.selectMsMax = ms }
            }
        }
    }

    /// Moi 30 giay: ghi vao nhat ky tinh trang gui du lieu (nhip hen gio co bi tre, GPS co bi cach quang, Bluetooth co nghen,
    /// may co nong / tiet kiem pin...) de lan sau biet chac vi sao chay nen bi roi du lieu.
    private func heartbeat() {
        let d = diag
        diag = Diag()
        diag.lastTick = d.lastTick
        let proto = protoProvider()
        let a = "30 s qua: giao thức \(proto), nhịp gửi \(d.ticks) lần (trễ tối đa \(d.tickGapMaxMs) ms), gửi \(d.framesSent) khung, bỏ \(d.framesSkipped) khung nghẽn, gửi \(d.setsSent) tập đường nhánh (\(d.setBytes) B)"
        let b = "GPS \(d.gpsFixes) lần (cách nhau tối đa \(d.gpsGapMaxMs) ms, phải dùng GPS đánh thức gửi \(d.gpsKicks) lần), chọn đường nhánh \(d.selects) lần (tối đa \(d.selectMsMax) ms)"
        let c = "máy \(DeviceInfo.thermalText()), tiết kiệm pin \(DeviceInfo.lowPower() ? "BẬT" : "tắt"), RAM trống \(MemInfo.headroomMB()) MB"
        AppLog.shared.add("NEN", a + ", " + b + ", " + c)
        AppLog.shared.add("NEN", sideStore.statLine())
        let extra = extraStats()
        if !extra.isEmpty { AppLog.shared.add("NEN", extra) }
    }

    // MARK: Gui

    private func tickSend() {
        guard isNavigating else { return }
        let now = Date()
        if diag.lastTick != .distantPast {
            let gap = Int(now.timeIntervalSince(diag.lastTick) * 1000)
            if gap > diag.tickGapMaxMs { diag.tickGapMaxMs = gap }
        }
        diag.lastTick = now
        diag.ticks += 1
        // Nghen thi bo CA khung ban do + duong nhanh (khung sau se moi hon) va khong ton cong tinh truoc cho khung bi bo
        let busy = isBusy()
        if !simulate && !busy { predictFromLastFix() }
        sendCounter += 1
        // Goi chi duong 0x01 moi 0.5 s; ban do + duong nhanh + ho nuoc moi khung (mapHz lan/giay)
        if now.timeIntervalSince(lastAlive) >= 30 {
            lastAlive = now
            TripStore.touch()
            if now.timeIntervalSince(navStartedAt) > 120 { TripStore.resumes = 0 }   // chay on dinh: khong tinh la vong lap sap
            let st = UIApplication.shared.applicationState == .active ? "đang mở" : "chạy nền"
            AppLog.shared.add("RAM", "\(MemInfo.footprintMB()) MB, app \(st), đã dẫn \(safeInt(now.timeIntervalSince(navStartedAt) / 60)) phút")
            heartbeat()
        }
        if now.timeIntervalSince(lastNavSend) >= 0.5, let pk = livePacket {
            lastNavSend = now
            let d = pk.encode()
            privateSent += 1
            if DevSettings.shared.unlocked { lastSent = d; sentCount = privateSent }
            onSend?(d)
            if privateSent % 10 == 1 {
                AppLog.shared.add("NAV", "gửi #\(privateSent): \(pk.turn.label) \(pk.distanceToTurn) m, tốc độ \(safeInt(currentSpeedKmh)) km/h, bản đồ \(mapPointCount) điểm, phạm vi \(lastRangeSent) m, \(sideData.count) gói đường/hồ, bỏ \(skipped) khung nghẽn")
            }
        }
        if busy {
            skipped += 1
            diag.framesSkipped += 1
            return
        }
        let proto = protoProvider()
        if proto != lastProto {   // vua doi giao thuc (ket noi lai / board khoi dong lai): board chua co tap nao -> gui lai tu dau
            lastProto = proto
            sentSel = nil
        }
        if let m = mapData {
            if proto >= 2 {
                sendMapV2(m, now: now)
            } else {
                onSend?(m)
                for d in sideData { onSend?(d) }
            }
            diag.framesSent += 1
        }
    }

    /// Giao thuc 2: neu co tap duong nhanh moi (hoac da > 6 s ke tu lan gui truoc, de board khoi mat khi rot goi) thi gui TRUOC,
    /// roi gui goi ban do kem phep bien doi (tap tren board) -> vi tri / huong hien tai. Hang doi Bluetooth giu nguyen thu tu nen
    /// board luon nhan tap truoc goi ban do tham chieu no.
    private func sendMapV2(_ map: Data, now: Date) {
        let epoch = dropEpochProvider()
        let dropped = epoch != seenDropEpoch
        seenDropEpoch = epoch
        if let latest = selection {
            var sendNew = false
            if let sent = sentSel {
                if latest.serial != sent.serial { sendNew = true }
            } else {
                sendNew = true
            }
            let resend = !sendNew && (dropped || now.timeIntervalSince(sentAt) >= 6)
            if sendNew || resend {
                if sendNew {
                    sentId = nextId
                    nextId = (nextId + 1) & 31
                    sentSel = latest
                }
                sentAt = now
                if let sel = sentSel {
                    let pk = sideStore.v2Packets(sel, id: sentId, maxWrite: maxWriteProvider())
                    var bytes = 0
                    for d in pk {
                        onSend?(d)
                        bytes += d.count
                    }
                    diag.setsSent += 1
                    diag.setBytes += bytes
                }
            }
        }
        var out = map
        if let sel = sentSel, let pose = mapPose {
            let d = FrameDelta(anchor: sel.anchor, anchorHeading: sel.heading, current: pose.c, currentHeading: pose.heading)
            out.append(UInt8(sentId & 31))
            out.append(contentsOf: SideRoadStore.le16Bytes(safeInt((d.tx * 10).rounded())))
            out.append(contentsOf: SideRoadStore.le16Bytes(safeInt((d.ty * 10).rounded())))
            out.append(contentsOf: SideRoadStore.le16Bytes(safeInt((d.deg * 10).rounded())))
        }
        onSend?(out)
    }
}

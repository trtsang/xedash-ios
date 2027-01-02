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

    /// O ban do nen board dang giu / can (giao thuc 3, de hien trong Dev mode).
    @Published var boardMap = ""

    // ---- Giao thuc 3 (board firmware v0.31+): board tu giu tuyen + ban do, tu ve muot va tu dem khoang cach toi cho re;
    // app chi gui MOT goi moi lan GPS. Bo bam tuyen + quyet dinh tinh lai duong cua no dung chung cho moi loai board.
    private let v3 = Nav3Driver()
    private let tiles = MapTileStore()
    private var useV3: Bool { protoProvider() >= 3 }
    /// Dang noi board firmware cu (giao thuc 1/2) hoac ban gia lap tren may tinh: phai gui khung ban do kieu cu.
    var legacyLink: () -> Bool = { false }
    /// Vua co goi moi cho board giao thuc 3: bao Bluetooth keo goi di ngay.
    var onKick: () -> Void = {}
    private var timerHz = 0.0
    private var lastSimTick = Date.distantPast
    private var lastSimFix = Date.distantPast
    private var warmed: CLLocationCoordinate2D?
    private var fallbackGen = -1
    private var v3Before = Nav3Link.Stats()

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

    init() {
        v3.link.cellProvider = { [weak self] in self?.tiles.cell($0) ?? .pending }
        v3.link.onLog = { AppLog.shared.add("NAV", $0) }
        v3.onWanted = { [weak self] list, _ in
            guard let self = self, self.useV3 else { return }
            self.tiles.want(list)
        }
        tiles.onReady = { [weak self] in
            guard let self = self else { return }
            self.v3.link.cellsChanged()
            self.onKick()
        }
        tiles.onLog = { AppLog.shared.add("DUONG", $0) }
    }

    // MARK: Noi voi Bluetooth (giao thuc 3)

    private static func clock() -> Double { Date().timeIntervalSinceReferenceDate }

    /// Board vua bao no hieu giao thuc nao (ngay sau khi noi).
    func boardConnected(proto: Int) {
        guard proto >= 3 else { return }
        if isNavigating {
            v3.link.linkUp()
            mapForBoard()
            restartSendTimer()
            onKick()
        } else if resumeDone || TripStore.load() == nil {
            onSend?(NavPacket.clearPacket())     // app vua mo lai ma khong dan duong: board thoi giu chuyen cu
        }
    }
    func boardDisconnected() {
        v3.link.linkDown()
        if isNavigating { restartSendTimer() }
    }
    /// Bluetooth con cho trong: lay goi ke tiep (vi tri moi nhat truoc, roi tuyen, roi o ban do).
    func nextBoardPacket(maxWrite: Int) -> Data? {
        guard isNavigating, let p = v3.link.pull(now: Navigator.clock(), maxWrite: maxWrite) else { return nil }
        return Data(p)
    }
    func boardAck(kind: UInt8, id: UInt8, status: UInt8, detail: UInt8) {
        v3.link.onAck(kind: kind, id: id, status: status, detail: detail, now: Navigator.clock())
        onKick()
    }
    /// Bat dau lay ban do nen cho tuyen dang chay (chi khi board can).
    private func mapForBoard() {
        guard useV3, let p = plan, let f = v3.frame else { return }
        if tilesFrame != f {
            tilesFrame = f
            tiles.use(VietMapKey.tileSource)
            tiles.begin(frame: f)
        }
        tiles.prefetch(lat: p.input.lat, lon: p.input.lon)
        v3.refreshCells()
    }
    private var tilesFrame: EnuFrame?

    // MARK: Tinh tuyen

    /// Hoi Apple Maps, toi da `limit` giay: chay nen luc song yeu MapKit co the treo rat lau, ma xe thi van dang chay.
    /// offline: mat mang / qua lau khong tra loi (hoi lai ngay cung vo ich), khac voi "khong co duong nao nhu yeu cau".
    private typealias AppleAnswer = (route: MKRoute?, why: String, offline: Bool)
    private static func askApple(_ r: MKDirections.Request, limit: Double) async -> AppleAnswer {
        typealias Answer = AppleAnswer
        /// Chi tra loi mot lan: Apple hoac dong ho, cai nao toi truoc. Luon dung tren luong chinh.
        final class Once {
            private var c: CheckedContinuation<Answer, Never>?
            init(_ c: CheckedContinuation<Answer, Never>) { self.c = c }
            var open: Bool { c != nil }
            func finish(_ route: MKRoute?, _ why: String, offline: Bool) {
                c?.resume(returning: (route, why, offline))
                c = nil
            }
        }
        return await withCheckedContinuation { (c: CheckedContinuation<Answer, Never>) in
            let d = MKDirections(request: r), once = Once(c)
            d.calculate { resp, err in
                let route = resp?.routes.first, why = err?.localizedDescription ?? "", off = (err as NSError?)?.domain == NSURLErrorDomain
                DispatchQueue.main.async { once.finish(route, why, offline: off) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) {
                if once.open { d.cancel() }
                once.finish(nil, L("quá lâu không trả lời"), offline: true)
            }
        }
    }

    /// Cai dat tuyen duong (man hinh Cai dat).
    private struct RouteOptions {
        var bike: Bool              // tranh duong cam xe may (mac dinh BAT)
        var avoidHighway: Bool
        var avoidToll: Bool
        static func load() -> RouteOptions {
            let ud = UserDefaults.standard
            return RouteOptions(bike: ud.object(forKey: "avoidCarOnly") as? Bool ?? true, avoidHighway: ud.bool(forKey: "avoidHighway"), avoidToll: ud.bool(forKey: "avoidToll"))
        }
    }

    // Dang phai di tam theo Apple Maps (tinh cho o to) vi chua hoi duoc duong cho xe may: luc dan duong tu hoi lai, duoc thi doi sang
    private var bikeRetry = false
    private var bikeTryAt = -1e9
    private var bikeTries = 0

    /// Huong xe dang chay (nil = dung yen / khong ro): Valhalla dung no de khong bat quay dau.
    private static func heading(_ g: GpsSample?) -> Double? { g.flatMap { $0.speed > 2.2 && $0.course >= 0 ? $0.course : nil } }

    /// Duong cho XE MAY: VIETMAP neu da co khoa, khong duoc thi OpenStreetMap. plan = nil: chua co duong, kem loi bao cho nguoi dung; retry: nen hoi lai sau (mang yeu / may chu ban).
    @MainActor
    private func bikePlan(from s: CLLocationCoordinate2D, heading: Double?, to dest: MKMapItem, avoidToll: Bool, timeout: Double) async -> (plan: RoutePlan?, note: String, retry: Bool) {
        let c = dest.placemark.coordinate, log = AppLog.shared
        var vmNote = ""
        if let access = VietMapKey.access {
            switch await VietMap.route(from: (s.latitude, s.longitude), heading: heading, to: (c.latitude, c.longitude), destination: dest.name ?? "Đích",
                                       access: access, timeout: timeout > 7 ? 6 : 3) {
            case .success(let i):
                log.add("TUYEN", "VIETMAP trả về đường cho xe máy \(safeInt(i.totalM)) m")
                return (RoutePlan(input: i, note: "VIETMAP, đường cho xe máy", source: .vietmap), "", false)
            case .failure(let f):
                log.add("TUYEN", "VIETMAP: \(f.text)")
                if [.badKey, .quota, .inactive, .usedUp].contains(f) { vmNote = L(f.text) + " " + L("Đang dùng đường của OpenStreetMap.") }   // viec nguoi dung phai tu sua: bao len man hinh
            }
        }
        let r = await Valhalla.bikeRoute(from: (s.latitude, s.longitude), heading: heading, to: (c.latitude, c.longitude), destination: dest.name ?? "Đích",
                                         avoidToll: avoidToll, english: AppLang.code == "en", timeout: timeout)
        switch r {
        case .ok(let a):
            log.add("TUYEN", "OpenStreetMap trả về đường cho xe máy \(safeInt(a.route.totalM)) m" + (a.motorwayM > 0 ? ", vẫn còn \(safeInt(a.motorwayM)) m cao tốc" : ""))
            return (RoutePlan(input: a.route, note: "OpenStreetMap, đường cho xe máy", source: .bike),
                    a.motorwayM > 0 ? L("Đường này vẫn còn đoạn cao tốc vì không tìm được đường tránh. Hãy để ý biển cấm xe máy.") : vmNote, false)
        case .noPath:
            log.add("TUYEN", "OpenStreetMap: không có đường nào cho xe máy tới đích")
            return (nil, L("Không có đường nào tránh hết đoạn cấm xe máy, đang dùng đường của Apple Maps. Hãy để ý biển cấm."), false)
        case .failed(let why):
            log.add("TUYEN", "Chưa hỏi được đường cho xe máy: \(why)")
            return (nil, L("Chưa hỏi được đường riêng cho xe máy, đang tạm dùng đường của Apple Maps. Hãy để ý biển cấm xe máy."), true)
        }
    }

    /// reroute: vi tri + huong luc xe roi tuyen (nil = tinh duong binh thuong). Tuyen cu giu nguyen cho toi khi co tuyen moi.
    ///
    /// "Tránh đường cấm xe máy" BAT (mac dinh): lay duong cho xe may tu VIETMAP (co khoa) hoac OpenStreetMap; Apple Maps duoc hoi CUNG LUC lam phuong an du phong nen
    /// may chu kia hong cung khong phai cho them. MapKit chi tinh duong cho o to, khong co cach nao bao no tranh duong cam xe may.
    ///
    /// TAT: Apple Maps truoc. Valhalla chi khi Apple khong tra loi duoc, hoac khi vua lo cho re ma Apple bat quay dau: MapKit khong nhan huong
    /// xe dang chay, con Valhalla thi co, nen no tim duoc duong di tiep.
    @MainActor
    func computeRoute(from start: CLLocationCoordinate2D?, reroute g: GpsSample? = nil) async {
        guard let dest = destination else { return }
        guard let start = start else {
            message = L("Chưa có vị trí GPS. Đợi một chút rồi thử lại.")
            return
        }
        let log = AppLog.shared
        message = L("Đang tính đường...")
        log.add("TUYEN", "Bắt đầu tính đường tới \"\(dest.name ?? "?")\" (cách \(safeInt(Geo.distance(start, dest.placemark.coordinate) / 1000)) km đường chim bay)")
        let opt = RouteOptions.load()
        let avoidAny = opt.bike || opt.avoidHighway || opt.avoidToll
        func makeRequest(avoid: Bool) -> MKDirections.Request {
            let r = MKDirections.Request()
            r.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
            r.destination = dest
            r.transportType = .automobile
            if avoid {
                r.highwayPreference = opt.bike || opt.avoidHighway ? .avoid : .any
                r.tollPreference = opt.avoidToll ? .avoid : .any
            }
            return r
        }
        /// Trong luc cho, nguoi dung da doi dich / huy tuyen / dung dan duong: bo ket qua.
        func stale() -> Bool { destination !== dest || (g != nil && !isNavigating) }
        let name = dest.name ?? "Đích", limit = g == nil ? 15.0 : 7.0
        var note = "", why = ""
        var fresh: RoutePlan?
        if avoidAny { log.add("TUYEN", "Tránh: đường cấm xe máy=\(opt.bike), cao tốc=\(opt.avoidHighway), trạm thu phí=\(opt.avoidToll)") }

        // 1. Duong cho xe may
        var standby: Task<AppleAnswer, Never>?
        var retry = false
        if opt.bike {
            standby = Task { @MainActor in await Navigator.askApple(makeRequest(avoid: true), limit: limit) }
            let r = await bikePlan(from: start, heading: Navigator.heading(g), to: dest, avoidToll: opt.avoidToll, timeout: g == nil ? 10 : 5)
            if stale() { return }
            fresh = r.plan
            note = r.note
            retry = r.retry
        }

        // 2. Apple Maps
        if fresh == nil {
            var route: MKRoute?, offline = false
            if let s = standby {
                (route, why, offline) = await s.value
            } else if avoidAny {
                (route, why, offline) = await Navigator.askApple(makeRequest(avoid: true), limit: limit)
            }
            if route == nil, !offline {
                (route, why, offline) = await Navigator.askApple(makeRequest(avoid: false), limit: limit)
                if route != nil, avoidAny, note.isEmpty {   // khong co duong nao tranh duoc: dung duong thuong va bao cho nguoi dung
                    note = L("Không có đường tránh được cao tốc / trạm thu phí, đang dùng đường thường.")
                    log.add("TUYEN", note)
                }
            }
            if stale() { return }
            if let r = route { log.add("TUYEN", "MapKit trả về tuyến \(safeInt(r.distance / 1000)) km, \(r.steps.count) bước, \(r.polyline.pointCount) điểm") }
            else { log.add("TUYEN", "Apple Maps không cho tuyến: \(why.isEmpty ? "không rõ lý do" : why)") }
            fresh = route.map { RoutePlan(route: $0, destinationName: name) }
            let back = g.map { p in fresh.map { Nav3Driver.startsBackwards($0.input, gps: p) } ?? false } ?? false
            if !opt.bike, fresh == nil || back {
                let c = dest.placemark.coordinate
                let other = await Valhalla.route(from: (start.latitude, start.longitude), heading: Navigator.heading(g), to: (c.latitude, c.longitude), destination: name,
                                                 avoidHighway: opt.avoidHighway, avoidToll: opt.avoidToll, english: AppLang.code == "en", timeout: fresh == nil ? 8 : 3)
                if stale() { return }
                if let o = other {
                    if let f = fresh {
                        // Di vong xa hon nhieu so voi quay dau thi thoi, quay dau
                        if let p = g, !Nav3Driver.startsBackwards(o, gps: p), o.totalM < f.total + 1500, o.totalM < f.total * 1.7 + 300 {
                            log.add("TUYEN", "Apple Maps bảo quay đầu (\(safeInt(f.total)) m); dùng đường đi tiếp của OpenStreetMap (\(safeInt(o.totalM)) m)")
                            fresh = RoutePlan(input: o, note: "OpenStreetMap (Valhalla)", source: .osmCar)
                        }
                    } else {
                        log.add("TUYEN", "Dùng tuyến dự phòng của OpenStreetMap (Valhalla)")
                        fresh = RoutePlan(input: o, note: "OpenStreetMap (Valhalla)", source: .osmCar)
                    }
                }
            }
        }
        guard let newPlan = fresh, newPlan.coords.count >= 2 else {
            message = why.isEmpty ? L("Không tìm thấy đường đi.") : Lf("Lỗi tính đường: %@", why)
            return
        }
        bikeRetry = retry
        bikeTryAt = Navigator.clock()
        if g == nil { bikeTries = 0 }
        adopt(newPlan, name: name, note: note)
        if !isNavigating, useV3 { tiles.use(VietMapKey.tileSource); tiles.prefetch(lat: newPlan.input.lat, lon: newPlan.input.lon) }      // tai truoc ban do doc tuyen, luc con mang tot
        if legacyLink() { sideStore.ensureLoaded(near: start) }   // tai truoc duong nhanh / ho nuoc quanh diem xuat phat
    }

    /// Dung tuyen moi (dang dan duong thi dua ngay cho board).
    private func adopt(_ p: RoutePlan, name: String, note: String) {
        let log = AppLog.shared
        log.add("TUYEN", "Đã xử lý tuyến: \(p.coords.count) điểm, \(p.maneuvers.count) chỗ rẽ, \(p.fit)")
        plan = p
        hint = 0
        message = note
        log.add("TUYEN", "Tới \"\(name)\": \(safeInt(p.total)) m, \(safeInt(p.travelTime / 60)) phút, \(p.maneuvers.count) chỗ rẽ")
        if isNavigating { installRoute(p) }
        for (i, m) in p.maneuvers.enumerated().prefix(40) {
            log.add("TUYEN", "#\(i + 1) +\(safeInt(m.along)) m  \"\(m.raw)\" → \(m.kind.label(exitNo: m.exitNo)) | tên đường: \(m.street.isEmpty ? "(trống)" : m.street)")
        }
    }

    /// Dang di tam theo duong cua Apple Maps: hoi lai duong cho xe may tu cho xe dang chay, duoc thi doi sang.
    private func retryBike(_ g: GpsSample, now: Double) {
        guard let dest = destination else { return }
        bikeTryAt = now
        bikeTries += 1
        let o = Nav3Driver.rerouteOrigin(g), old = plan
        Task { @MainActor in
            let r = await self.bikePlan(from: CLLocationCoordinate2D(latitude: o.lat, longitude: o.lon), heading: Navigator.heading(g), to: dest,
                                        avoidToll: RouteOptions.load().avoidToll, timeout: 6)
            // Trong luc cho: da dung, doi dich, hoac da co tuyen khac
            guard self.isNavigating, self.destination === dest, self.plan === old, !self.v3.rerouting else { return }
            self.bikeRetry = r.retry
            guard let p = r.plan, p.coords.count >= 2 else { return }
            AppLog.shared.add("TUYEN", "Đổi từ đường của Apple Maps sang đường cho xe máy")
            self.adopt(p, name: dest.name ?? "Đích", note: r.note)
            self.onKick()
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
        simDist = 0
        lastSimTick = .distantPast
        lastSimFix = .distantPast
        v3Before = v3.link.stats
        if let p = plan, let c = p.coords.first {
            v3.begin(lat: c.latitude, lon: c.longitude)
            v3.simulated = simulate
            v3.link.lead = simulate ? 0 : DevSettings.shared.gpsLead
            installRoute(p)
        }
        restartSendTimer()
        onStarted?()   // LocationService: bat GPS chinh xac cao + chay nen cho den khi dung dan duong
    }

    func stop() {
        if isNavigating { AppLog.shared.add("NAV", "Dừng dẫn đường") }
        isNavigating = false
        UIApplication.shared.isIdleTimerDisabled = false
        stopTimers()
        v3.end()
        tiles.end()
        tilesFrame = nil
        boardMap = ""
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

    /// Nhip hen gio can co luc nay. Board giao thuc 3 tu ve lay: chi can nhip nhanh luc dang gui tuyen / ban do, con lai 2 lan/giay
    /// (truoc day luon 10 lan/giay nen iPhone nong va lag). Khong noi board: chi cap nhat man hinh dien thoai.
    private func wantedHz() -> Double {
        if useV3 { return v3.link.hasUploads ? 10 : 2 }
        return legacyLink() ? effectiveHz() : 2
    }

    private func restartSendTimer() {
        sendTimer?.invalidate()
        timerHz = wantedHz()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / timerHz, repeats: true) { [weak self] _ in
            self?.tickSend()
        }
        RunLoop.main.add(t, forMode: .common)
        sendTimer = t
        simTimer?.invalidate()
        simTimer = nil
        if simulate {
            let st = Timer.scheduledTimer(withTimeInterval: legacyLink() ? 0.1 : 0.5, repeats: true) { [weak self] _ in self?.tickSim() }
            RunLoop.main.add(st, forMode: .common)
            simTimer = st
        }
    }

    /// App xuong nen / len lai.
    func setBackground(_ bg: Bool) {
        guard inBackground != bg else { return }
        inBackground = bg
        if isNavigating {
            restartSendTimer()
            AppLog.shared.add("NEN", "\(bg ? "Xuống nền" : "Mở lại app"): nhịp gửi \(String(format: "%.0f", timerHz)) lần/giây, giao thức \(protoProvider())")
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
            if useV3 {
                // tai truoc ban do quanh cho dang dung ngay khi mo man hinh ban do
                if warmed.map({ Geo.distance($0, loc.coordinate) > 800 }) ?? true {
                    warmed = loc.coordinate
                    tiles.use(VietMapKey.tileSource)
                    tiles.prefetch(lat: [loc.coordinate.latitude], lon: [loc.coordinate.longitude])
                }
            } else if legacyLink() {
                sideStore.ensureLoaded(near: loc.coordinate)
            }
        }
        if isNavigating { feedV3(loc) }
        ingest(loc)
        // Du phong khi o nen: neu bo hen gio bi iOS tri hoan (> 1.5 s khong chay), moi lan GPS bao ve (~1 lan/giay) van gui chi duong
        // -> board khong bao gio mat tin hieu chi vi hen gio cua app nen bi bop.
        if isNavigating, useV3, !v3.link.hasUploads { return }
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
        let now = Date()
        let dt = lastSimTick == .distantPast ? 0 : min(2, max(0, now.timeIntervalSince(lastSimTick)))
        lastSimTick = now
        simDist = min(plan.total, simDist + simSpeed * dt)
        let done = simDist >= plan.total
        let (c, brg) = plan.coordinate(atDistance: simDist)
        let loc = CLLocation(coordinate: c, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                             course: brg, speed: done ? 0 : simSpeed, timestamp: now)
        if now.timeIntervalSince(lastSimFix) >= 0.95 {      // board nhan vi tri gia lap 1 lan/giay, giong het GPS that
            lastSimFix = now
            feedV3(loc)
        }
        guard isNavigating else { return }
        ingest(loc)
        if done, message.isEmpty { message = L("Mô phỏng đã đến nơi.") }
    }

    // MARK: Bam tuyen, tinh lai duong (moi loai board)

    /// Dat tuyen moi cho bo bam tuyen + board giao thuc 3.
    private func installRoute(_ p: RoutePlan) {
        var here: GpsSample?
        if !simulate, let r = lastReal, r.horizontalAccuracy >= 0, r.horizontalAccuracy < 100 {
            let age = Date().timeIntervalSince(r.timestamp)
            if age < 20 {
                here = sample(r)
            } else if age < 900 {
                // Truoc khi dan duong iOS chi bao khi xe dich chuyen > 10 m: vi tri cu nghia la xe van dung yen o do
                var g = sample(r)
                g.speed = 0
                g.course = -1
                g.time = Navigator.clock()
                here = g
            }
        }
        let ok = v3.setRoute(p.input, here: here, now: Navigator.clock())
        mapForBoard()
        if let r = v3.route {
            AppLog.shared.add("NAV", ok ? "Tuyến cho board: \(r.x.count) điểm, \(r.mans.count) chỗ rẽ, \(r.blob.count) byte" : "Tuyến không đổi sang dạng của board được")
        }
        onKick()
    }

    private func sample(_ l: CLLocation) -> GpsSample {
        var g = GpsSample()
        g.lat = l.coordinate.latitude
        g.lon = l.coordinate.longitude
        g.speed = l.speed >= 0 ? l.speed : -1
        let courseOK = l.course >= 0 && (l.courseAccuracy < 0 || l.courseAccuracy < 70)
        g.course = courseOK ? l.course : -1
        g.accuracy = l.horizontalAccuracy
        g.time = l.timestamp.timeIntervalSinceReferenceDate
        return g
    }

    /// Mot lan GPS: bam tuyen, gui vi tri cho board, xe roi tuyen thi hoi duong moi.
    private func feedV3(_ loc: CLLocation) {
        let now = Navigator.clock()
        let g = sample(loc)
        guard now - g.time < 8, g.accuracy >= 0 else { return }          // vi tri cu iOS con giu tu truoc: bo
        v3.link.lead = simulate ? 0 : DevSettings.shared.gpsLead
        v3.fix(g, now: now)
        if v3.needsReroute(now: now) { reroute(g, now: now) }
        else if bikeRetry, !simulate, !v3.rerouting, v3.arrivedAt == nil, bikeTries < 8, now - bikeTryAt > 25, RouteOptions.load().bike { retryBike(g, now: now) }
        onKick()
        let off = v3.rerouting || (v3.tracker.offRoute && v3.arrivedAt == nil)
        if offRoute != off { offRoute = off }
        if v3.arrivedAt != nil, !arrivedHandled {
            arrivedHandled = true
            if !simulate { TripStore.clear() }   // da toi noi: lan mo sau dung tu dan tiep toi dich cu
            AppLog.shared.add("NAV", "Đã tới nơi")
        }
        useFallbackIfNeeded(near: loc.coordinate)
        endIfArrived(now)
    }

    private func reroute(_ g: GpsSample, now: Double) {
        AppLog.shared.add("NAV", "Rời tuyến (cách \(safeInt(v3.tracker.offset)) m, \(v3.tracker.wrongWay >= 4 ? "đi ngược chiều" : "\(v3.tracker.offCount) lần GPS")), tính lại đường")
        v3.rerouteStarted(now: now)
        let o = Nav3Driver.rerouteOrigin(g)
        Task { @MainActor in
            await self.computeRoute(from: CLLocationCoordinate2D(latitude: o.lat, longitude: o.lon), reroute: g)
            self.v3.rerouteEnded()
            self.onKick()
        }
    }

    /// Toi noi 45 giay thi tu ket thuc (GPS + Bluetooth khong chay ngam vo ich neu quen bam dung).
    private func endIfArrived(_ now: Double) {
        guard isNavigating, let t = v3.arrivedAt, now - t > 45 else { return }
        AppLog.shared.add("NAV", "Tới nơi đã 45 giây: tự kết thúc dẫn đường")
        stop()
        message = L("Đã tới nơi, đã tự dừng dẫn đường.")
    }

    /// May chu ban do loi keo dai: lay tam duong quanh xe tu Overpass (nguon cu) de board van co duong nhanh.
    private func useFallbackIfNeeded(near c: CLLocationCoordinate2D) {
        guard useV3, isNavigating, tiles.failing else { return }
        sideStore.ensureLoaded(near: c)
        if sideStore.generation != fallbackGen, let f = sideStore.shapes() {
            fallbackGen = sideStore.generation
            tiles.setFallback(f.list, lat: f.center.latitude, lon: f.center.longitude, radius: f.radius)
        }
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
        if legacyLink() { updateMap(plan: plan, loc: loc, progress: p) }
        publishUI()
        if DevSettings.shared.showOSM { showSideRoads(near: loc.coordinate) }
    }

    /// Dev mode "Ve du lieu OSM len ban do dien thoai".
    private func showSideRoads(near c: CLLocationCoordinate2D) {
        sideStore.ensureLoaded(near: c)
        guard osmGen != sideStore.generation else { return }
        osmGen = sideStore.generation
        let sn = sideStore.snapshot()
        osmRoads = sn.roads
        osmWaters = sn.waters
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
        if useV3 {
            let p = v3.link.progress, t = v3.link.routeReady ? "\(p.have)/\(p.need) ô" : "đang gửi tuyến"
            if boardMap != t { boardMap = t }
        }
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
        guard !resumeDone, !isNavigating, plan == nil, destination == nil else { return }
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
        if useV3 {
            let n = v3.link.stats, o = v3Before, p = v3.link.progress
            v3Before = n
            AppLog.shared.add("NEN", "30 s qua: giao thức 3, GPS \(d.gpsFixes) lần (cách nhau tối đa \(d.gpsGapMaxMs) ms), gửi \(n.fixes - o.fixes) vị trí, \(n.tilesSent - o.tilesSent) ô bản đồ, \(n.routesSent - o.routesSent) tuyến, tổng \((n.bytes - o.bytes) / 1024) KB, gửi lại \(n.resends - o.resends), hỏng \(n.bad - o.bad); board có \(p.have)/\(p.need) ô, tuyến \(v3.link.routeReady ? "đủ" : "CHƯA CÓ"); lệch tuyến \(safeInt(v3.tracker.offset)) m; máy \(DeviceInfo.thermalText()), tiết kiệm pin \(DeviceInfo.lowPower() ? "BẬT" : "tắt")")
            tiles.statLine { AppLog.shared.add("NEN", $0) }
            let extra = extraStats()
            if !extra.isEmpty { AppLog.shared.add("NEN", extra) }
            return
        }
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
        if now.timeIntervalSince(lastAlive) >= 30 {
            lastAlive = now
            TripStore.touch()
            if now.timeIntervalSince(navStartedAt) > 120 { TripStore.resumes = 0 }   // chay on dinh: khong tinh la vong lap sap
            let st = UIApplication.shared.applicationState == .active ? "đang mở" : "chạy nền"
            AppLog.shared.add("RAM", "\(MemInfo.footprintMB()) MB, app \(st), đã dẫn \(safeInt(now.timeIntervalSince(navStartedAt) / 60)) phút")
            heartbeat()
        }
        endIfArrived(Navigator.clock())
        guard isNavigating else { return }
        if abs(wantedHz() - timerHz) > 0.1 { restartSendTimer() }
        if useV3 {                      // board giao thuc 3: khong co khung ban do nao phai gui, chi cap luot cho phan tuyen / o ban do con thieu
            lastProto = 3
            v3.tick(now: Navigator.clock())
            onKick()
            return
        }
        guard legacyLink() else { return }
        // Nghen thi bo CA khung ban do + duong nhanh (khung sau se moi hon) va khong ton cong tinh truoc cho khung bi bo
        let busy = isBusy()
        if !simulate && !busy { predictFromLastFix() }
        sendCounter += 1
        // Goi chi duong 0x01 moi 0.5 s; ban do + duong nhanh + ho nuoc moi khung (mapHz lan/giay)
        if now.timeIntervalSince(lastNavSend) >= 0.5, let pk = livePacket {
            lastNavSend = now
            let d = pk.encode()
            privateSent += 1
            if DevSettings.shared.unlocked { lastSent = d; sentCount = privateSent }
            onSend?(d)
            if privateSent % 10 == 1 {
                AppLog.shared.add("NAV", "gửi #\(privateSent): \(pk.kind.label(exitNo: pk.exitNo)) \(pk.distanceToTurn) m, tốc độ \(safeInt(currentSpeedKmh)) km/h, bản đồ \(mapPointCount) điểm, phạm vi \(lastRangeSent) m, \(sideData.count) gói đường/hồ, bỏ \(skipped) khung nghẽn")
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

import Foundation

/// Mot lan do vi tri (khong phu thuoc CoreLocation de kiem tra duoc tren may tinh).
struct GpsSample {
    var lat = 0.0, lon = 0.0
    var speed = -1.0        // m/s, am = khong biet
    var course = -1.0       // do, am = khong biet
    var accuracy = 10.0     // m
    var time = 0.0          // giay, cung dong ho voi `now`
}

/// Tuyen do dich vu chi duong tra ve, chua doi he toa do.
struct Nav3RouteInput {
    var lat: [Double], lon: [Double]
    var steps: [TurnText.Step]
    var destination = ""
    var totalM = 0.0, timeS = 0.0
    /// Cho re da biet san (index chi vao lat / lon). Rong thi suy ra tu steps.
    var mans: [Nav3Man] = []
}

/// Bo nao chi duong giao thuc 3 phia dien thoai: giu tuyen, bam tuyen, quyet dinh khi nao tinh lai duong, chon o ban do can co.
/// Logic thuan (khong CoreLocation / UIKit): Tests/nav3 chay duoc tren may tinh, ke ca noi thang voi ma cua board.
final class Nav3Driver {
    let link = Nav3Link()
    private(set) var frame: EnuFrame?
    private(set) var route: Nav3Route?
    private(set) var tracker = RouteTracker()
    private(set) var last: GpsSample?
    /// Luc toi noi (nil = chua toi). Da toi thi khong tinh lai duong nua.
    private(set) var arrivedAt: Double?
    private(set) var rerouting = false
    var simulated = false
    /// Danh sach o ban do can co vua doi (quan trong nhat truoc).
    var onWanted: ([CellID], EnuFrame) -> Void = { _, _ in }

    private var lastRx = -1e9               // luc nhan lan GPS gan nhat (dong ho cua `now`)
    private var noGps = false
    private var noGpsPushAt = -1e9
    private var grantAt = -1.0
    private var wantedAt: Vec2?
    private var anchor: Nav3RouteInput?     // tuyen dat luc chua biet xe o dau: lan GPS dau tien se noi doan tu xe toi tuyen
    private var travelled = 0.0             // quang duong da chay tu luc co tuyen nay
    private var lastReroute = -1e9
    private var rerouteGap = Nav3Driver.minGap
    private static let minGap = 4.0, maxGap = 30.0

    /// Toc do gui ban do / tuyen (goi moi giay). Goi vi tri khong tinh vao day.
    static let uploadRate = 55.0

    // MARK: Vong doi

    var active: Bool { frame != nil }

    /// Bat dau mot chuyen: phien moi, goc toa do moi.
    func begin(lat: Double, lon: Double) {
        let f = EnuFrame(lat: lat, lon: lon)
        frame = f
        route = nil
        tracker.reset()
        last = nil
        arrivedAt = nil
        rerouting = false
        lastRx = -1e9
        noGps = false
        grantAt = -1
        wantedAt = nil
        travelled = 0
        lastReroute = -1e9
        rerouteGap = Nav3Driver.minGap
        link.start(origin: f)
    }

    func end() {
        frame = nil
        route = nil
        anchor = nil
        last = nil
        arrivedAt = nil
        rerouting = false
        link.stop()
    }

    // MARK: Tuyen

    /// Dat tuyen (lan dau hoac vua tinh lai). `here`: cho xe dang dung/chay, nil = khong biet (mo phong).
    @discardableResult
    func setRoute(_ r: Nav3RouteInput, here: GpsSample?, now: Double) -> Bool {
        guard let f = frame, r.lat.count == r.lon.count, r.lat.count >= 2 else { return false }
        var pts: [Vec2] = []
        pts.reserveCapacity(r.lat.count + 2)
        for i in r.lat.indices { pts.append(Vec2(f.x(r.lon[i]), f.y(r.lat[i]))) }
        let lead = here.map { Nav3Driver.approach(pts, from: Vec2(f.x($0.lon), f.y($0.lat)), gps: $0) } ?? ([], false)
        let shift = lead.0.count
        var extra = 0.0
        if shift > 0 {
            let all = lead.0 + [pts[0]]
            for i in 1..<all.count { extra += Poly.dist(all[i - 1], all[i]) }
        }
        let full = lead.0 + pts
        var mans: [Nav3Man]
        if r.mans.isEmpty {
            let steps = r.steps.map { TurnText.Step(index: $0.index + shift, text: $0.text, length: $0.length) }
            mans = TurnText.maneuvers(points: full, steps: steps, destination: r.destination, start: shift)
        } else {
            mans = r.mans.map { var m = $0; m.index += shift; return m }
        }
        if lead.1 {                                     // dau tuyen nguoc huong dang chay: bao quay dau (diem thu hai cua doan noi)
            let street = mans.first { $0.type == NavTurn.none && $0.index <= shift }?.name ?? ""
            mans.removeAll { $0.index <= shift }
            mans.insert(Nav3Man(index: 1, type: .uTurn, angle: 180, name: street), at: 0)
        }
        guard let n = Nav3Route(points: full, mans: mans, totalM: r.totalM + extra, timeS: r.timeS) else { return false }
        route = n
        anchor = here == nil && !simulated ? r : nil
        tracker.reset()
        travelled = 0
        wantedAt = nil
        link.setRoute(n)
        if let g = here {
            if last == nil { lastRx = now }             // dem gio "mat GPS" tu luc nay
            track(g)
        }
        refreshWanted()
        pushFix()
        return true
    }

    /// Doan noi tu xe toi dau tuyen. Dich vu chi duong khong biet xe dang chay huong nao, nen:
    ///  * dau tuyen cach xe mot quang (san nha, xe da chay them luc cho tinh duong): noi thang tu xe toi do;
    ///  * tuyen bat dau nguoc huong dang chay: chay toi them mot doan roi quay dau (true).
    static func approach(_ p: [Vec2], from me: Vec2, gps g: GpsSample) -> ([Vec2], Bool) {
        let moving = g.speed > 2.2 && g.course >= 0
        // cho gan xe nhat tren 200 m dau tuyen
        var best = Double.infinity, s = 0.0, at = 0.0, dir = 0.0
        for i in 1..<p.count {
            let a = p[i - 1], dx = p[i].x - a.x, dy = p[i].y - a.y, l2 = dx * dx + dy * dy, l = l2.squareRoot()
            if l2 > 0 {
                let t = max(0, min(1, ((me.x - a.x) * dx + (me.y - a.y) * dy) / l2))
                let ex = a.x + dx * t - me.x, ey = a.y + dy * t - me.y, d = (ex * ex + ey * ey).squareRoot()
                if d < best { best = d; at = s + l * t; dir = Poly.bearing(a, p[i]) }
            }
            s += l
            if s > 200 { break }
        }
        let start = Poly.dist(me, p[0])
        if moving {
            // huong 25 m dau tuyen
            var q = p[p.count - 1], acc = 0.0
            for i in 1..<p.count { acc += Poly.dist(p[i - 1], p[i]); if acc >= 25 { q = p[i]; break } }
            let first = Poly.bearing(p[0], q)
            let c = g.course * .pi / 180, ux = sin(c), uy = cos(c)
            let ahead = (p[0].x - me.x) * ux + (p[0].y - me.y) * uy, side = abs((p[0].x - me.x) * uy - (p[0].y - me.y) * ux)
            if abs(Poly.turn(g.course, first)) > 135, start < 200 {
                if ahead > 10, side < 35 { return ([me], true) }                    // quay dau ngay dau tuyen (o phia truoc xe)
                let d = max(35, g.speed * 4)
                return ([me, Vec2(me.x + ux * d, me.y + uy * d)], true)             // dau tuyen o sau lung: quay dau o phia truoc mot doan
            }
            if best < 18, at > 0.5, abs(Poly.turn(g.course, dir)) < 70 { return ([], false) }   // dang o tren tuyen roi
        } else if best < 6 {
            return ([], false)
        }
        return start > 4 && start < 250 ? ([me], false) : ([], false)
    }

    // MARK: Vi tri

    func fix(_ g: GpsSample, now: Double) {
        guard frame != nil else { return }
        if let l = last, let f = frame, g.speed > 0.8 {
            let d = Poly.dist(Vec2(f.x(l.lon), f.y(l.lat)), Vec2(f.x(g.lon), f.y(g.lat)))
            if d < 200 { travelled += d }
        }
        lastRx = now
        noGps = false
        if let a = anchor {
            anchor = nil
            if let f = frame, !Nav3Driver.approach(zip(a.lat, a.lon).prefix(400).map { Vec2(f.x($1), f.y($0)) }, from: Vec2(f.x(g.lon), f.y(g.lat)), gps: g).0.isEmpty {
                setRoute(a, here: g, now: now)
                return
            }
        }
        track(g)
        if arrivedAt == nil, let r = route, let s = tracker.s, tracker.offCount == 0, tracker.everOn {
            let left = r.length - s
            if left < 20 || (left < 40 && g.speed >= 0 && g.speed < 1.5) { arrivedAt = now }
        }
        refreshWanted()
        pushFix()
        grant(now)
    }

    private func track(_ g: GpsSample) {
        last = g
        guard let f = frame, let r = route else { return }
        tracker.update(r, x: f.x(g.lon), y: f.y(g.lat), accuracy: g.accuracy, course: g.course >= 0 && g.speed > 0.8 ? g.course : nil, speed: max(0, g.speed))
    }

    /// Goi deu dan (hen gio): cap luot gui ban do, phat hien mat GPS.
    func tick(now: Double) {
        guard frame != nil else { return }
        grant(now)
        if last != nil, now - lastRx > 4, now - noGpsPushAt > 1.5 {
            noGps = true
            noGpsPushAt = now
            pushFix()
        }
    }
    private func grant(_ now: Double) {
        let dt = grantAt < 0 ? 0.1 : min(1.2, max(0, now - grantAt))
        let n = Int(dt * Nav3Driver.uploadRate)
        if n > 0 { link.grant(n); grantAt = now }
    }

    private func pushFix() {
        guard let f = frame, let g = last else { return }
        var p = Nav3Fix()
        p.validAt = g.time
        p.x = f.x(g.lon); p.y = f.y(g.lat)
        p.accuracy = max(0, g.accuracy)
        p.routeId = link.currentRouteId
        if g.speed >= 0 { p.speed = g.speed; p.flags |= Nav3Fix.hasSpeed }
        if g.course >= 0, g.speed > 0.8 { p.course = g.course; p.flags |= Nav3Fix.hasCourse }
        if route != nil, let s = tracker.s {
            p.s = s
            p.offset = tracker.offset
            if tracker.onRoute { p.flags |= Nav3Fix.onRoute }
            if tracker.offRoute, arrivedAt == nil, tracker.everOn || travelled > 70 { p.flags |= Nav3Fix.offRoute }
        }
        if simulated { p.flags |= Nav3Fix.simulated }
        if noGps { p.flags |= Nav3Fix.noGps }
        if rerouting { p.flags |= Nav3Fix.rerouting }
        if arrivedAt != nil { p.flags |= Nav3Fix.arrived }
        link.setFix(p)
    }

    // MARK: Tinh lai duong

    /// Xe that su da roi tuyen va dang luc nen hoi lai dich vu chi duong.
    func needsReroute(now: Double) -> Bool {
        guard let g = last, route != nil, arrivedAt == nil, !rerouting, !simulated, tracker.offRoute, g.accuracy >= 0, g.accuracy < 65 else { return false }
        if g.speed < 1.2, tracker.offset < 150 { return false }                 // dung yen: GPS troi trong nha / duoi mai che
        if !tracker.everOn, travelled < 70 { return false }                     // con trong san / hem, chua ra toi dau tuyen
        return now - lastReroute >= rerouteGap
    }
    func rerouteStarted(now: Double) {
        // Lech lien tuc (co tinh di duong khac): gian dan cac lan hoi 4 -> 8 -> 16 -> 30 giay
        rerouteGap = now - lastReroute < 45 ? min(Nav3Driver.maxGap, rerouteGap * 2) : Nav3Driver.minGap
        lastReroute = now
        rerouting = true
        pushFix()
    }
    func rerouteEnded() {
        rerouting = false
        pushFix()
    }
    /// Diem xuat phat de hoi duong khi xe dang chay: phia truoc mot doan, vi toi luc co tuyen thi xe da o do.
    static func rerouteOrigin(_ g: GpsSample) -> (lat: Double, lon: Double) {
        guard g.speed > 2.2, g.course >= 0 else { return (g.lat, g.lon) }
        let d = min(60, g.speed * 2.4 + 6), c = g.course * .pi / 180, f = EnuFrame(lat: g.lat, lon: g.lon)
        return (f.lat(f.y(g.lat) + cos(c) * d), f.lon(f.x(g.lon) + sin(c) * d))
    }

    /// Tuyen vua tim duoc co bat xe quay dau ngay khong (dau tuyen nguoc huong dang chay).
    static func startsBackwards(_ r: Nav3RouteInput, gps g: GpsSample) -> Bool {
        guard r.lat.count >= 2, g.speed > 2.2, g.course >= 0 else { return false }
        let f = EnuFrame(lat: g.lat, lon: g.lon)
        return approach(zip(r.lat, r.lon).prefix(200).map { Vec2(f.x($1), f.y($0)) }, from: Vec2(0, 0), gps: g).1
    }

    // MARK: O ban do

    /// Bao lai danh sach o can co (vua noi board, vua doi kho ban do).
    func refreshCells() {
        wantedAt = nil
        refreshWanted()
    }
    private func refreshWanted() {
        guard let f = frame else { return }
        let here: Vec2
        if let g = last { here = Vec2(f.x(g.lon), f.y(g.lat)) } else if let r = route { here = r.point(at: 0) } else { return }
        if let w = wantedAt, Poly.dist(w, here) < 60 { return }
        wantedAt = here
        let list = Nav3Link.cells(around: here, route: route, s: route == nil ? nil : (tracker.s ?? 0))
        link.setWanted(list)
        onWanted(list, f)
    }
}

import CoreLocation
import MapKit

struct Maneuver {
    let along: Double   // vi tri doc theo tuyen (m)
    let turn: Turn
    let street: String
    var raw: String = ""   // loi chi dan goc cua MapKit (de ghi nhat ky)
}

struct Progress {
    let along: Double   // quang duong da di doc theo tuyen (m)
    let offset: Double  // khoang cach lech khoi tuyen (m)
    let segment: Int
}

extension MKMultiPoint {
    var coordinates: [CLLocationCoordinate2D] {
        var arr = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0), count: pointCount)
        getCoordinates(&arr, range: NSRange(location: 0, length: pointCount))
        return arr
    }
}

/// Doi Double sang Int an toan (NaN / vo cuc / qua lon khong lam app sap).
@inline(__always) func safeInt(_ d: Double) -> Int {
    guard d.isFinite else { return 0 }
    return Int(max(-1e9, min(1e9, d)))
}

enum Geo {
    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = 6371000.0
        let p1 = a.latitude * .pi / 180, p2 = b.latitude * .pi / 180
        let dp = p2 - p1
        let dl = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    /// Huong di tu a den b, do (0 = Bac, theo chieu kim dong ho).
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let p1 = a.latitude * .pi / 180, p2 = b.latitude * .pi / 180
        let dl = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Chenh lech goc chuan hoa ve (-180, 180]. Duong = re phai, am = re trai.
    static func angleDelta(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    static func turn(forDelta d: Double) -> Turn {
        let a = abs(d)
        if a < 25 { return .straight }
        if a < 55 { return d < 0 ? .slightLeft : .slightRight }
        if a < 150 { return d < 0 ? .left : .right }
        return .uTurn
    }
}

/// Tuyen duong da lam phang: danh sach diem, quang duong tich luy, cac cho re.
final class RoutePlan {
    let coords: [CLLocationCoordinate2D]
    let cum: [Double]
    let maneuvers: [Maneuver]
    let total: Double
    let travelTime: TimeInterval
    let polyline: MKPolyline
    /// Duong ve tren ban do dien thoai: rut gon con <= ~1500 diem (tuyen xa co the co hang tram nghin diem).
    let displayCoords: [CLLocationCoordinate2D]

    init(route: MKRoute, destinationName: String) {
        var pts: [CLLocationCoordinate2D] = []
        var stepStart: [Int] = []
        for step in route.steps {
            stepStart.append(pts.count)
            for c in step.polyline.coordinates {
                if let last = pts.last, Geo.distance(last, c) < 0.5 { continue }
                pts.append(c)
            }
        }
        coords = pts
        var cumulative = [Double](repeating: 0, count: pts.count)
        if pts.count > 1 {
            for i in 1..<pts.count {
                cumulative[i] = cumulative[i - 1] + Geo.distance(pts[i - 1], pts[i])
            }
        }
        cum = cumulative
        total = cumulative.last ?? 0
        travelTime = route.expectedTravelTime
        polyline = route.polyline
        let stride = max(1, pts.count / 1500)
        var disp: [CLLocationCoordinate2D] = []
        disp.reserveCapacity(pts.count / stride + 2)
        for i in Swift.stride(from: 0, to: pts.count, by: stride) { disp.append(pts[i]) }
        if let l = pts.last, let dl = disp.last, dl.latitude != l.latitude || dl.longitude != l.longitude { disp.append(l) }
        displayCoords = disp

        var list: [Maneuver] = []
        let lastIdx = max(0, pts.count - 1)
        for (k, step) in route.steps.enumerated() where k > 0 {
            let idx = min(stepStart[k], lastIdx)
            if idx <= 0 || idx >= lastIdx { continue }
            // diem truoc/sau it nhat 8 m de do huong ro hon.
            var back = idx - 1
            while back > 0 && cumulative[idx] - cumulative[back] < 8 { back -= 1 }
            var fwd = idx + 1
            while fwd < lastIdx && cumulative[fwd] - cumulative[idx] < 8 { fwd += 1 }
            let inB = Geo.bearing(pts[back], pts[idx])
            let outB = Geo.bearing(pts[idx], pts[fwd])
            let geoTurn = Geo.turn(forDelta: Geo.angleDelta(from: inB, to: outB))
            // Huong re uu tien theo loi chi dan cua MapKit (chinh xac hon hinh hoc); khong doc duoc thi dung hinh hoc.
            let parts = RoutePlan.splitInstruction(step.instructions)
            let t = RoutePlan.turnFromText(parts.action) ?? geoTurn
            list.append(Maneuver(along: cumulative[idx], turn: t, street: parts.street, raw: step.instructions))
        }
        list.append(Maneuver(along: cumulative.last ?? 0, turn: .arrive, street: destinationName))
        maneuvers = list
    }

    /// Tach loi chi dan (vd "Rẽ phải vào Nguyễn Huệ" / "Turn right onto Main St") thanh hanh dong + ten duong.
    /// Khong co ten duong thi `street` rong (board se hien huong re).
    static func splitInstruction(_ text: String) -> (action: String, street: String) {
        let markers = [" vào ", " trên ", " theo ", " tới ", " onto ", " on ", " toward ", " towards "]
        var best: (Range<String.Index>)?
        for m in markers {   // tim tren chinh chuoi goc (khong lowercased) de chi so luon hop le
            if let r = text.range(of: m, options: .caseInsensitive), best == nil || r.lowerBound < best!.lowerBound { best = r }
        }
        guard let r = best else { return (text, "") }
        let action = String(text[text.startIndex..<r.lowerBound])
        let street = String(text[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " .,;:"))
        return (action, street)
    }

    /// Doan huong re tu loi chi dan (tieng Viet / tieng Anh).
    static func turnFromText(_ action: String) -> Turn? {
        let t = action.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "đ", with: "d")
        // cau kieu "diem den o ben phai" khong phai la re phai
        if ["diem den", "destination", "arrive", "da den", "den noi"].contains(where: { t.contains($0) }) { return nil }
        func has(_ keys: [String]) -> Bool { keys.contains { t.contains($0) } }
        if has(["quay dau", "u-turn", "u turn"]) { return .uTurn }
        let left = has(["trai", "left"]), right = has(["phai", "right"])
        let slight = has(["chech", "slight", "bear", "keep", "giu ben", "di cheo"])
        if left && !right { return slight ? .slightLeft : .left }
        if right && !left { return slight ? .slightRight : .right }
        if has(["thang", "straight", "continue", "tiep tuc", "head"]) { return .straight }
        return nil
    }

    /// Chieu vi tri len tuyen. `hint` la doan hien tai de tim nhanh.
    func progress(of c: CLLocationCoordinate2D, hint: Int) -> Progress {
        guard coords.count > 1 else { return Progress(along: 0, offset: 0, segment: 0) }
        func search(_ lo: Int, _ hi: Int) -> Progress {
            var best = Progress(along: 0, offset: .infinity, segment: lo)
            let a0 = max(0, lo), b0 = min(coords.count - 1, hi)
            if a0 >= b0 { return best }
            for i in a0..<b0 {
                let a = coords[i], b = coords[i + 1]
                let k = cos(a.latitude * .pi / 180) * 111_320.0
                let bx = (b.longitude - a.longitude) * k
                let by = (b.latitude - a.latitude) * 110_540.0
                let px = (c.longitude - a.longitude) * k
                let py = (c.latitude - a.latitude) * 110_540.0
                let len2 = bx * bx + by * by
                let t = len2 > 0 ? min(1, max(0, (px * bx + py * by) / len2)) : 0
                let d = hypot(px - t * bx, py - t * by)
                if d < best.offset {
                    best = Progress(along: cum[i] + t * (cum[i + 1] - cum[i]), offset: d, segment: i)
                }
            }
            return best
        }
        let local = search(hint - 30, hint + 250)
        if local.offset < 40 { return local }
        let global = search(0, coords.count - 1)
        return global.offset < local.offset ? global : local
    }

    func coordinate(atDistance s: Double) -> (CLLocationCoordinate2D, Double) {
        guard coords.count > 1 else { return (coords.first ?? CLLocationCoordinate2D(), 0) }
        let d = min(max(0, s), total)
        var lo = 0, hi = cum.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cum[mid] <= d { lo = mid } else { hi = mid }
        }
        let seg = max(cum[hi] - cum[lo], 0.0001)
        let t = (d - cum[lo]) / seg
        let a = coords[lo], b = coords[hi]
        let c = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                       longitude: a.longitude + (b.longitude - a.longitude) * t)
        return (c, Geo.bearing(a, b))
    }

    func packet(along: Double) -> NavPacket {
        let remaining = max(0, total - along)
        let eta = total > 0 ? safeInt((travelTime * (remaining / total) / 60).rounded(.up)) : 0
        if remaining < 25 {
            return NavPacket(turn: .arrive, distanceToTurn: safeInt(remaining), etaMinutes: 0,
                             remainingMeters: safeInt(remaining), street: maneuvers.last?.street ?? "")
        }
        let m = maneuvers.first(where: { $0.along > along + 3 }) ?? maneuvers[maneuvers.count - 1]
        return NavPacket(turn: m.turn, distanceToTurn: safeInt(max(0, m.along - along)), etaMinutes: eta,
                         remainingMeters: safeInt(remaining), street: m.street)
    }
}

// MARK: - Ban do don gian gui cho board

struct MapData {
    var heading: Int = 0          // huong xe (do) - de board xoay la ban
    var arrivalMinutes: Int = 0xFFFF  // gio den (phut tu 0h), 0xFFFF = khong biet
    var speedKmh: Int = 0xFFFF        // toc do dien thoai do duoc (km/h), 0xFFFF = khong biet
    var range: Int
    var points: [(Int, Int)]
    var maneuverIndex: Int?
    var endsAtDestination: Bool

    /// Goi 0x02: [02, co, tam nhin u16, so diem, chi so diem re, (x int16, y int16) * N], little-endian, don vi met.
    func encode() -> Data {
        var d = Data([0x02, endsAtDestination ? 1 : 0])
        d.append(contentsOf: MapData.le16(UInt16(clamping: range)))
        d.append(UInt8(points.count))
        d.append(UInt8(maneuverIndex ?? 0xFF))
        for (x, y) in points {
            d.append(contentsOf: MapData.le16(UInt16(bitPattern: Int16(clamping: x))))
            d.append(contentsOf: MapData.le16(UInt16(bitPattern: Int16(clamping: y))))
        }
        d.append(contentsOf: MapData.le16(UInt16(clamping: ((heading % 360) + 360) % 360)))
        d.append(contentsOf: MapData.le16(UInt16(clamping: arrivalMinutes)))
        d.append(contentsOf: MapData.le16(UInt16(clamping: speedKmh)))
        return d
    }

    private static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
}

extension RoutePlan {
    /// Lay doan duong phia truoc xe, doi sang toa do met (goc = xe, +y = huong xe di, +x = ben phai), rut gon con <= maxPoints diem.
    func mapData(at c: CLLocationCoordinate2D, heading: Double, along: Double,
                 range: Double, maxPoints: Int) -> MapData {
        // Doan tuyen can ve: du dai de phu het khung hinh, ke ca khi tuyen re ngang sau cho re
        // (truoc day chi 1.3 lan tam nhin nen doan duong moi sau cho re bi cut ngan).
        let endAlong = min(total, along + range * 3.6)
        let nextMan = maneuvers.first(where: { $0.along > along + 3 && $0.along < endAlong && $0.turn != .arrive })

        var coordsOut: [CLLocationCoordinate2D] = [c]
        var forced = Set<Int>()
        let start = coordinate(atDistance: along).0
        coordsOut.append(start)
        var lastAlong = along
        if let first = cum.firstIndex(where: { $0 > along }) {
            var i = first
            while i < coords.count && cum[i] < endAlong {
                coordsOut.append(coords[i])
                if let m = nextMan, abs(cum[i] - m.along) < 0.01 { forced.insert(coordsOut.count - 1) }
                lastAlong = cum[i]
                i += 1
            }
        }
        if lastAlong < endAlong - 0.5 {
            coordsOut.append(coordinate(atDistance: endAlong).0)
        }

        // sang met cuc bo, xoay theo huong xe
        let th = heading * .pi / 180
        let cs = cos(th), sn = sin(th)
        let kx = cos(c.latitude * .pi / 180) * 111_320.0
        let local: [(Double, Double)] = coordsOut.map { p in
            let dx = (p.longitude - c.longitude) * kx
            let dy = (p.latitude - c.latitude) * 110_540.0
            return (dx * cs - dy * sn, dx * sn + dy * cs)
        }

        // Cat doan nam ngoai khung hinh board (giu diem dau tien vuot ra ngoai de net ve ke tiep het man hinh)
        var limit = local.count
        let xLim = range * 2.8, yLim = range * 1.5
        for i in 1..<max(1, local.count) where abs(local[i].0) > xLim || local[i].1 > yLim {
            limit = i + 1
            break
        }
        let view = Array(local.prefix(limit))
        forced = forced.filter { $0 < view.count }

        var tol = 2.0
        var kept = RoutePlan.simplify(view, forced: forced, tol: tol)
        var guardCount = 0
        while kept.count > maxPoints && guardCount < 40 {
            tol *= 1.35
            kept = RoutePlan.simplify(view, forced: forced, tol: tol)
            guardCount += 1
        }
        if kept.count > maxPoints {
            // van con thua: lay deu, luon giu diem dau, diem cuoi va diem re
            let must = Set([kept.first!, kept.last!] + forced.filter { kept.contains($0) })
            let extra = kept.filter { !must.contains($0) }
            let room = max(0, maxPoints - must.count)
            var pick = Set(must)
            if room > 0 && !extra.isEmpty {
                let step = Double(extra.count) / Double(room)
                for k in 0..<room { pick.insert(extra[min(extra.count - 1, Int(Double(k) * step))]) }
            }
            kept = kept.filter { pick.contains($0) }
        }

        let pts = kept.map { (safeInt(view[$0].0.rounded()), safeInt(view[$0].1.rounded())) }
        var manIdx: Int?
        if let f = forced.first, let k = kept.firstIndex(of: f) { manIdx = k }
        return MapData(range: safeInt(range.rounded()), points: pts, maneuverIndex: manIdx,
                       endsAtDestination: endAlong >= total - 0.5 && limit == local.count)
    }

    /// Douglas-Peucker, giu nguyen cac diem bat buoc (forced). Tra ve chi so cac diem giu lai.
    static func simplify(_ p: [(Double, Double)], forced: Set<Int>, tol: Double) -> [Int] {
        let n = p.count
        guard n > 2 else { return Array(0..<n) }
        var keep = [Bool](repeating: false, count: n)
        keep[0] = true
        keep[n - 1] = true
        for f in forced where f > 0 && f < n - 1 { keep[f] = true }

        func segDist(_ i: Int, _ a: Int, _ b: Int) -> Double {
            let (ax, ay) = p[a], (bx, by) = p[b], (px, py) = p[i]
            let vx = bx - ax, vy = by - ay
            let len2 = vx * vx + vy * vy
            let t = len2 > 0 ? max(0, min(1, ((px - ax) * vx + (py - ay) * vy) / len2)) : 0
            return hypot(px - (ax + t * vx), py - (ay + t * vy))
        }
        func dp(_ lo: Int, _ hi: Int) {
            guard hi - lo > 1 else { return }
            var best = -1.0, idx = -1
            for i in (lo + 1)..<hi {
                let d = segDist(i, lo, hi)
                if d > best { best = d; idx = i }
            }
            if best > tol, idx >= 0 {
                keep[idx] = true
                dp(lo, idx)
                dp(idx, hi)
            }
        }
        let anchors = (0..<n).filter { keep[$0] }
        for k in 0..<(anchors.count - 1) { dp(anchors[k], anchors[k + 1]) }
        return (0..<n).filter { keep[$0] }
    }
}

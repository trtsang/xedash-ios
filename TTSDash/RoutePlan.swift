import CoreLocation
import MapKit

struct Maneuver {
    let along: Double   // vi tri doc theo tuyen (m)
    let turn: Turn
    let street: String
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
            let t = Geo.turn(forDelta: Geo.angleDelta(from: inB, to: outB))
            list.append(Maneuver(along: cumulative[idx], turn: t, street: step.instructions))
        }
        list.append(Maneuver(along: cumulative.last ?? 0, turn: .arrive, street: destinationName))
        maneuvers = list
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
        let eta = total > 0 ? Int((travelTime * (remaining / total) / 60).rounded(.up)) : 0
        if remaining < 25 {
            return NavPacket(turn: .arrive, distanceToTurn: Int(remaining), etaMinutes: 0,
                             remainingMeters: Int(remaining), street: maneuvers.last?.street ?? "")
        }
        let m = maneuvers.first(where: { $0.along > along + 3 }) ?? maneuvers[maneuvers.count - 1]
        return NavPacket(turn: m.turn, distanceToTurn: Int(max(0, m.along - along)), etaMinutes: eta,
                         remainingMeters: Int(remaining), street: m.street)
    }
}

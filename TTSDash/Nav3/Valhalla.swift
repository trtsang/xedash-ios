import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Dich vu chi duong du phong: Valhalla tren du lieu OpenStreetMap (may chu cong cong cua FOSSGIS, app Android cung dung).
/// Chi goi khi Apple Maps khong tra loi duoc, hoac khi vua lo cho re ma Apple bat quay dau: Valhalla nhan duoc HUONG xe dang chay nen tim duong di tiep.
enum Valhalla {
    static let url = "https://valhalla1.openstreetmap.de/route"
    /// Chi dung khi kiem tra tren may tinh.
    static var testFetch: ((Data) -> Data?)?

    static func body(from a: (lat: Double, lon: Double), heading: Double?, to b: (lat: Double, lon: Double), avoidHighway: Bool, avoidToll: Bool, english: Bool) -> Data? {
        var p: [String: Any] = ["lat": a.lat, "lon": a.lon, "type": "break"]
        if let h = heading, h.isFinite {
            p["heading"] = (Int(h.rounded()) % 360 + 360) % 360
            p["heading_tolerance"] = 80
        }
        var auto: [String: Any] = [:]
        if avoidHighway { auto["use_highways"] = 0.0 }
        if avoidToll { auto["use_tolls"] = 0.0 }
        let o: [String: Any] = [
            "locations": [p, ["lat": b.lat, "lon": b.lon, "type": "break"]],
            "costing": "auto", "costing_options": ["auto": auto],
            "directions_options": ["units": "kilometers", "language": english ? "en-US" : "vi-VN"],
        ]
        return try? JSONSerialization.data(withJSONObject: o)
    }

    static func route(from a: (lat: Double, lon: Double), heading: Double?, to b: (lat: Double, lon: Double), destination: String,
                      avoidHighway: Bool, avoidToll: Bool, english: Bool, timeout: Double = 6) async -> Nav3RouteInput? {
        guard let q = body(from: a, heading: heading, to: b, avoidHighway: avoidHighway, avoidToll: avoidToll, english: english), let u = URL(string: url) else { return nil }
        if let t = testFetch { return t(q).flatMap { parse($0, destination: destination) } }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.httpBody = q
        r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.setValue("TTSDash (iOS; e-bike display; github.com/trtsang/xedash-ios)", forHTTPHeaderField: "User-Agent")
        return await load(r).flatMap { parse($0, destination: destination) }
    }

    private static func load(_ r: URLRequest) async -> Data? {
        await withCheckedContinuation { (c: CheckedContinuation<Data?, Never>) in
            URLSession.shared.dataTask(with: r) { d, resp, _ in c.resume(returning: (resp as? HTTPURLResponse)?.statusCode == 200 ? d : nil) }.resume()
        }
    }

    // MARK: Doc ket qua

    static func parse(_ d: Data, destination: String) -> Nav3RouteInput? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let trip = o["trip"] as? [String: Any], let legs = trip["legs"] as? [[String: Any]] else { return nil }
        var lat: [Double] = [], lon: [Double] = []
        struct Raw { var at: Int; var type: Int; var name: String; var exit: Int; var length: Double }
        var raw: [Raw] = []
        for leg in legs {
            let s = decode(leg["shape"] as? String ?? "")
            if s.count < 2 { continue }
            var index: [Int] = []                       // diem cua doan nay -> diem tren ca tuyen
            for (la, lo) in s {
                if let l = lat.last, let m = lon.last, abs(l - la) < 1e-7, abs(m - lo) < 1e-7 { index.append(lat.count - 1); continue }
                lat.append(la); lon.append(lo)
                index.append(lat.count - 1)
            }
            for m in leg["maneuvers"] as? [[String: Any]] ?? [] {
                let i = max(0, min(s.count - 1, int(m["begin_shape_index"])))
                let names = m["street_names"] as? [String] ?? []
                raw.append(Raw(at: index[i], type: int(m["type"]), name: names.first.map { TurnText.tidy($0) } ?? "", exit: int(m["roundabout_exit_count"]), length: dbl(m["length"]) * 1000))
            }
        }
        guard lat.count >= 2, !raw.isEmpty else { return nil }
        let f = EnuFrame(lat: lat[0], lon: lon[0])
        let p = (0..<lat.count).map { Vec2(f.x(lon[$0]), f.y(lat[$0])) }
        var mans: [Nav3Man] = []
        for (k, m) in raw.enumerated() {
            if m.at >= p.count - 1 || (4...6).contains(m.type) { continue }
            guard let t = turn(m.type) else {                       // khong phai cho re: chi doi ten duong
                if !m.name.isEmpty { mans.append(Nav3Man(index: m.at, type: NavTurn.none, name: m.name)) }
                continue
            }
            var n = Nav3Man(index: m.at, type: t, angle: Int(TurnText.angle(p, at: m.at).rounded()), name: m.name)
            if t == .roundabout {
                n.exitNo = max(0, min(9, m.exit))
                n.angle = Int(TurnText.roundaboutAngle(p, at: m.at, stepLength: m.length + 60).rounded())
                if k + 1 < raw.count, raw[k + 1].type == 27, !raw[k + 1].name.isEmpty { n.name = raw[k + 1].name }
            }
            mans.append(n)
        }
        let end: NavTurn = raw.last?.type == 5 ? .arriveRight : (raw.last?.type == 6 ? .arriveLeft : .arrive)
        mans.append(Nav3Man(index: p.count - 1, type: end, name: destination))
        let sum = trip["summary"] as? [String: Any]
        var len = 0.0
        for i in 1..<p.count { len += Poly.dist(p[i - 1], p[i]) }
        var r = Nav3RouteInput(lat: lat, lon: lon, steps: [], destination: destination, totalM: len, timeS: dbl(sum?["time"]))
        r.mans = mans
        return r
    }

    /// Ma maneuver cua Valhalla -> cho re. nil = di tiep, khong phai re.
    static func turn(_ t: Int) -> NavTurn? {
        switch t {
        case 9: return .slightRight
        case 10: return .right
        case 11: return .sharpRight
        case 12: return .uTurnRight
        case 13: return .uTurn
        case 14: return .sharpLeft
        case 15: return .left
        case 16: return .slightLeft
        case 18, 20, 23, 37: return .keepRight
        case 19, 21, 24, 38: return .keepLeft
        case 26: return .roundabout
        default: return nil
        }
    }

    private static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
    private static func dbl(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    /// Duong ma hoa kieu Google, 6 so le.
    static func decode(_ s: String) -> [(Double, Double)] {
        var out: [(Double, Double)] = [], la = 0, lo = 0
        let b = Array(s.utf8)
        var i = 0
        func next() -> Int? {
            var v = 0, sh = 0
            while i < b.count {
                let c = Int(b[i]) - 63
                i += 1
                if c < 0 || sh > 35 { return nil }
                v |= (c & 31) << sh
                if c < 32 { return v & 1 != 0 ? ~(v >> 1) : v >> 1 }
                sh += 5
            }
            return nil
        }
        while i < b.count {
            guard let x = next(), let y = next() else { break }
            la += x; lo += y
            guard abs(la) <= 90_000_000, abs(lo) <= 180_000_000 else { break }
            out.append((Double(la) / 1e6, Double(lo) / 1e6))
        }
        return out
    }
}

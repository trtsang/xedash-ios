import Foundation

/// Mot muc chi dan tren tuyen (theo thu tu di).
struct Nav3Man: Equatable {
    var index: Int          // diem tren tuyen
    var type: NavTurn
    var exitNo = 0          // vong xuyen: loi ra thu may (0 = khong ro)
    var angle = 0           // do, duong = phai
    var name = ""           // ten duong SAU cho re nay
}

/// Tuyen da doi sang he phang cua phien, rut gon va lam tron DUNG nhu board nhan (decimet), nen quang duong doc tuyen `s` hai ben giong het nhau.
final class Nav3Route {
    let x: [Double], y: [Double]        // m, da lam tron 0,1 m
    let s: [Double]                     // m, cong don
    let mans: [Nav3Man]
    let blob: [UInt8]
    let totalM: Double, timeS: Double   // so cua dich vu chi duong (de hien)
    var length: Double { s.last ?? 0 }

    /// points: tuyen day du (m, he phien); mans.index chi vao points. nil neu tuyen rong.
    init?(points: [Vec2], mans src: [Nav3Man], totalM: Double, timeS: Double, maxBytes: Int = 40_000) {
        guard points.count >= 2 else { return nil }
        var list = src.filter { $0.index >= 0 && $0.index < points.count }
        if list.count > 250, let last = list.last {        // tuyen cuc dai: giu cac cho re gan truoc + diem den
            list = Array(list.prefix(249)) + [last]
        }
        let forced = list.map { $0.index }
        var tol = 0.7
        var best: (x: [Int], y: [Int], mans: [Nav3Man])?
        var data: [UInt8] = []
        while true {                                       // rut gon manh dan cho toi khi vua so byte
            let kept = Poly.simplify(points, tol: tol, keep: forced)
            guard let r = Nav3Route.quantize(points, kept: kept, mans: list) else { return nil }
            data = Nav3Route.encode(x: r.x, y: r.y, mans: r.mans, totalM: totalM, timeS: timeS)
            best = r
            if (data.count <= maxBytes && r.x.count < 65_000) || tol > 60 { break }
            tol *= 1.6
        }
        guard let r = best else { return nil }
        var acc = 0.0
        var ss: [Double] = []
        ss.reserveCapacity(r.x.count)
        for i in 0..<r.x.count {
            if i > 0 {
                let dx = Double(r.x[i] - r.x[i - 1]), dy = Double(r.y[i] - r.y[i - 1])
                acc += (dx * dx + dy * dy).squareRoot() * 0.1
            }
            ss.append(acc)
        }
        x = r.x.map { Double($0) * 0.1 }
        y = r.y.map { Double($0) * 0.1 }
        s = ss
        mans = r.mans
        blob = data
        self.totalM = totalM
        self.timeS = timeS
    }

    private static func quantize(_ p: [Vec2], kept: [Int], mans: [Nav3Man]) -> (x: [Int], y: [Int], mans: [Nav3Man])? {
        var x: [Int] = [], y: [Int] = [], at = [Int: Int](minimumCapacity: mans.count)
        let need = Set(mans.map { $0.index })
        for i in kept {
            let qx = Int((p[i].x * 10).rounded()), qy = Int((p[i].y * 10).rounded())
            if let lx = x.last, let ly = y.last, lx == qx, ly == qy {      // trung diem truoc: khong them
                if need.contains(i) { at[i] = x.count - 1 }
                continue
            }
            x.append(qx); y.append(qy)
            if need.contains(i) { at[i] = x.count - 1 }
        }
        guard x.count >= 2 else { return nil }
        let out = mans.compactMap { m -> Nav3Man? in
            guard let k = at[m.index] else { return nil }
            var n = m
            n.index = k
            return n
        }
        return (x, y, out)
    }

    private static func encode(x: [Int], y: [Int], mans: [Nav3Man], totalM: Double, timeS: Double) -> [UInt8] {
        var w = Nav3Writer(reserve: x.count * 3 + mans.count * 24 + 20)
        w.u8(1); w.u8(0); w.u16(x.count); w.u8(mans.count)
        w.u32(Int(max(0, min(4e9, totalM * 10)).rounded())); w.u32(Int(max(0, min(4e9, timeS)).rounded()))
        var px = 0, py = 0
        for i in 0..<x.count {
            w.zigzag(x[i] - px); w.zigzag(y[i] - py)
            px = x[i]; py = y[i]
        }
        for m in mans {
            w.u16(m.index); w.u8(Int(m.type.rawValue)); w.u8(max(0, min(255, m.exitNo)))
            w.u8(Int((Double(m.angle) / 2).rounded()))                  // i8, don vi 2 do
            let name = utf8Prefix(m.name, 60)
            w.u8(name.count); w.raw(name)
        }
        w.seal()
        return w.bytes
    }

    /// Ten duong dang dung san (NFC: phong chu tren board chi co ky tu ghep san), cat gon theo ky tu.
    static func utf8Prefix(_ s: String, _ limit: Int) -> [UInt8] {
        var out: [UInt8] = []
        for ch in s.precomposedStringWithCanonicalMapping {
            let u = Array(String(ch).utf8)
            if out.count + u.count > limit { break }
            out.append(contentsOf: u)
        }
        return out
    }

    // MARK: Vi tri doc tuyen

    func segment(at q: Double) -> Int {
        var lo = 0, hi = s.count - 1
        while hi - lo > 1 {
            let m = (lo + hi) / 2
            if s[m] <= q { lo = m } else { hi = m }
        }
        return lo
    }
    func point(at q0: Double) -> Vec2 {
        let q = max(0, min(length, q0)), i = segment(at: q), l = s[i + 1] - s[i]
        let t = l > 0 ? (q - s[i]) / l : 0
        return Vec2(x[i] + (x[i + 1] - x[i]) * t, y[i] + (y[i + 1] - y[i]) * t)
    }
    /// Huong tuyen (do) quanh s, day cung `span` met.
    func heading(at q: Double, span: Double = 12) -> Double {
        let a = max(0, min(length - 1, q - span / 2))
        return Poly.bearing(point(at: a), point(at: min(length, a + span)))
    }

    struct Match { var s: Double; var offset: Double; var cost: Double }

    /// Chieu vi tri len tuyen. Uu tien doan cung huong dang chay (duong hai chieu tach lan, cau vuot, tuyen di roi quay lai cung duong)
    /// va gan cho dang di (`near`); lech qua thi tim lai tren ca tuyen.
    func match(x px: Double, y py: Double, course: Double?, speed: Double, near: Double?) -> Match {
        func scan(_ from: Int, _ to: Int, useNear: Bool) -> Match {
            var best = Match(s: near ?? 0, offset: .infinity, cost: .infinity)
            if from >= to { return best }
            for i in from..<to {
                let ax = x[i], ay = y[i], dx = x[i + 1] - ax, dy = y[i + 1] - ay
                let l2 = dx * dx + dy * dy
                if l2 <= 0 { continue }
                let t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2))
                let ex = ax + dx * t - px, ey = ay + dy * t - py
                let d2 = ex * ex + ey * ey
                if d2 >= best.cost { continue }
                var cost = d2
                if let c = course, speed > 2.2 {
                    var h = atan2(dx, dy) * 180 / .pi
                    if h < 0 { h += 360 }
                    let a = abs(Poly.turn(h, c))
                    cost += a < 50 ? 0 : (a < 110 ? 200 : 1200)
                }
                let q = s[i] + (s[i + 1] - s[i]) * t
                if useNear, let n = near {
                    let ds = q - n
                    if ds < -12 { let k = (-ds - 12) * 0.6; cost += k * k }
                    else if ds > 200 { let k = (ds - 200) * 0.15; cost += k * k }
                }
                if cost < best.cost { best = Match(s: q, offset: d2.squareRoot(), cost: cost) }
            }
            return best
        }
        let n = s.count - 1
        guard let c = near else { return scan(0, n, useNear: false) }
        let lo = segment(at: max(0, c - 80)), hi = min(n, segment(at: min(length, c + max(300, speed * 10 + 150))) + 1)
        let local = scan(lo, hi, useNear: true)
        if local.cost <= 1600 { return local }              // cach <= 40 m, dung chieu, gan cho dang di
        let all = scan(0, n, useNear: false)
        return all.cost < local.cost * 0.6 ? all : local
    }
}

/// Theo doi xe con tren tuyen khong. Bao lech nhanh (~3 lan GPS) nhung khong bi lua boi GPS troi trong pho nha cao.
struct RouteTracker {
    private(set) var s: Double?
    private(set) var offset = 0.0
    private(set) var offCount = 0
    private(set) var wrongWay = 0
    private(set) var everOn = false      // da tung o tren tuyen nay chua (vua bat dau: xe con trong hem / bai do)
    private(set) var fixes = 0

    /// Dang tren tuyen (board bam tuyen). Mot lan GPS le loi khong lam mat bam tuyen.
    var onRoute: Bool { offCount < 2 && wrongWay < 4 && s != nil }
    var offRoute: Bool { offCount >= 3 || wrongWay >= 4 }

    static func limit(accuracy: Double) -> Double { min(60, max(26, accuracy * 1.6 + 12)) }

    mutating func reset() { self = RouteTracker() }

    mutating func update(_ r: Nav3Route, x: Double, y: Double, accuracy: Double, course: Double?, speed: Double) {
        let m = r.match(x: x, y: y, course: course, speed: speed, near: s)
        fixes += 1
        offset = m.offset
        let lim = RouteTracker.limit(accuracy: accuracy)
        // Vua bo lo cho re: xe cu di thang trong khi tuyen da re di huong khac. Khong doi toi luc cach xa han moi biet.
        var skew = false
        if let c = course, speed > 3, m.offset > 12 { skew = abs(Poly.turn(r.heading(at: m.s + 9, span: 10), c)) > 60 }
        if m.offset > lim {
            offCount += (m.offset > lim * 2 ? 2 : 1) + (skew ? 1 : 0)
        } else if skew {
            offCount += 1
        } else {
            offCount = 0
            everOn = true
        }
        // Lech qua gioi han thi giu nguyen cho cu: mot lan GPS nhay lung tung khong duoc keo minh sang nhanh khac cua tuyen
        if m.offset <= lim || s == nil { s = m.s }
        if m.offset <= lim, let c = course, speed > 2.5, m.s > 5, m.s < r.length - 5 {
            wrongWay = abs(Poly.turn(r.heading(at: m.s), c)) > 125 ? wrongWay + 1 : 0
        } else if speed > 2.5 {
            wrongWay = 0
        }
    }
}

import Foundation

/// O ban do 512 m trong he phang cua phien (board giu toi da 64 o).
struct CellID: Hashable {
    var x: Int, y: Int
    static let size = 512.0
    static func containing(_ p: Vec2) -> CellID { CellID(x: Int((p.x / size).rounded(.down)), y: Int((p.y / size).rounded(.down))) }
    var center: Vec2 { Vec2((Double(x) + 0.5) * CellID.size, (Double(y) + 0.5) * CellID.size) }
}

/// Cat cac net ban do vao tung o, rut gon, lam tron 0,25 m va dong goi thanh khoi O BAN DO cua giao thuc 3.
enum CellBuilder {
    /// Thu tu ve cua board: cong vien, nuoc, roi duong tu nho toi lon
    static let order: [UInt8] = [9, 8, 0, 1, 2, 3, 4]
    private static let tolerance: [Double] = [1.5, 1.0, 0.8, 0.7, 0.7]

    /// maxBytes: khu dan cu day dac thi bo dan hem nho / rut gon them cho toi khi vua. Tra ve nil neu o trong (board tu to mau dat).
    static func build(_ id: CellID, features: [TileShape], frame: EnuFrame, maxBytes: Int = 5200) -> [UInt8]? {
        let x0 = Double(id.x) * CellID.size, y0 = Double(id.y) * CellID.size, sz = CellID.size
        let lo0 = frame.lon(x0 - 2), lo1 = frame.lon(x0 + sz + 2), la0 = frame.lat(y0 - 2), la1 = frame.lat(y0 + sz + 2)
        var lines: [(cls: UInt8, pts: [Vec2])] = []
        var areas: [(cls: UInt8, pts: [Vec2])] = []
        for f in features where f.maxLon >= lo0 && f.minLon <= lo1 && f.maxLat >= la0 && f.minLat <= la1 {
            var p: [Vec2] = []
            p.reserveCapacity(f.lon.count)
            for i in 0..<f.lon.count { p.append(Vec2(frame.x(f.lon[i]) - x0, frame.y(f.lat[i]) - y0)) }
            if f.isArea {
                let c = clipPolygon(p, 0, 0, sz + 1.5, sz + 1.5)          // chom 1,5 m sang o ben canh: khong ho khe khi ve
                if c.count >= 3 && abs(area(c)) > 60 { areas.append((f.cls, c)) }
            } else {
                clipPolyline(p, sz) { lines.append((f.cls, $0)) }
            }
        }
        if lines.isEmpty && areas.isEmpty { return nil }
        for level in 0..<6 {
            var out: [(cls: UInt8, pts: [(Int, Int)])] = []
            for a in areas {
                var tol = level == 0 ? 1.5 : 3.0 * Double(level)
                while true {
                    let q = quantize(simplifyRing(a.pts, tol: tol))
                    if q.count <= 250 {
                        if q.count >= 3 { out.append((a.cls, q)) }
                        break
                    }
                    tol *= 1.7
                }
            }
            for l in lines {
                let len = length(l.pts)
                // muc 1: bo hem cut; 2: bo het hem / loi di; 3+: bo them duong nho ngan
                if l.cls == 0 && (level >= 2 || (level == 1 && len < 60)) { continue }
                if l.cls == 1 && level >= 3 && len < [40.0, 80.0, 140.0][min(2, level - 3)] { continue }
                if len < (l.cls == 0 ? 8 : 3) { continue }
                let tol = tolerance[Int(min(4, l.cls))] * (level == 0 ? 1 : 1.6 + 0.5 * Double(level))
                let q = quantize(Poly.simplify(l.pts, tol: tol).map { l.pts[$0] })
                if q.count < 2 { continue }
                var i = 0
                while i < q.count - 1 {                                        // mot net toi da 255 diem: net dai thi chia, trung mot diem noi
                    let j = min(q.count, i + 250)
                    out.append((l.cls, Array(q[i..<j])))
                    i = j - 1
                }
            }
            if out.isEmpty { return nil }
            let b = encode(id, out)
            if b.count <= maxBytes || level == 5 { return b.count <= 40_000 ? b : nil }
        }
        return nil
    }

    static func encode(_ id: CellID, _ list: [(cls: UInt8, pts: [(Int, Int)])]) -> [UInt8] {
        var w = Nav3Writer(reserve: 4096)
        w.u8(1); w.u16(id.x); w.u16(id.y); w.u16(min(65_535, list.count))
        for c in order {
            for l in list where l.cls == c {
                w.u8(Int(c)); w.u8(l.pts.count)
                w.u16(l.pts[0].0); w.u16(l.pts[0].1)
                for i in 1..<l.pts.count {
                    w.zigzag(l.pts[i].0 - l.pts[i - 1].0)
                    w.zigzag(l.pts[i].1 - l.pts[i - 1].1)
                }
            }
        }
        w.seal()
        return w.bytes
    }

    // MARK: hinh hoc

    private static func quantize(_ p: [Vec2]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        out.reserveCapacity(p.count)
        for q in p {
            let v = (max(0, min(2054, Int((q.x * 4).rounded()))), max(0, min(2054, Int((q.y * 4).rounded()))))
            if let l = out.last, l.0 == v.0, l.1 == v.1 { continue }
            out.append(v)
        }
        return out
    }
    private static func length(_ p: [Vec2]) -> Double {
        var s = 0.0
        for i in 1..<p.count { s += Poly.dist(p[i - 1], p[i]) }
        return s
    }
    private static func area(_ p: [Vec2]) -> Double {
        var a = 0.0, q = p[p.count - 1]
        for r in p { a += q.x * r.y - r.x * q.y; q = r }
        return a / 2
    }
    /// Rut gon vong kin: neo them diem xa diem dau nhat de Douglas-Peucker khong lam xep hinh.
    private static func simplifyRing(_ p: [Vec2], tol: Double) -> [Vec2] {
        guard p.count > 4 else { return p }
        var far = 0, best = -1.0
        for i in 1..<p.count { let d = Poly.dist(p[0], p[i]); if d > best { best = d; far = i } }
        var q = p
        q.append(p[0])
        var r = Poly.simplify(q, tol: tol, keep: [far]).map { q[$0] }
        r.removeLast()
        return r
    }
    /// Cat net gap khuc theo o [0, sz] x [0, sz]; moi doan lien tuc nam trong o goi `emit` mot lan.
    private static func clipPolyline(_ p: [Vec2], _ sz: Double, _ emit: ([Vec2]) -> Void) {
        var cur: [Vec2] = []
        for i in 0..<max(0, p.count - 1) {
            guard let (a, b, full) = MVT.clipSeg((p[i].x, p[i].y), (p[i + 1].x, p[i + 1].y), 0, 0, sz, sz) else {
                if cur.count > 1 { emit(cur) }
                cur = []
                continue
            }
            if cur.isEmpty { cur.append(Vec2(a.0, a.1)) }
            cur.append(Vec2(b.0, b.1))
            if !full {
                if cur.count > 1 { emit(cur) }
                cur = []
            }
        }
        if cur.count > 1 { emit(cur) }
    }
    /// Sutherland-Hodgman theo khung chu nhat.
    static func clipPolygon(_ p0: [Vec2], _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Vec2] {
        var p = p0
        for e in 0..<4 {
            if p.isEmpty { break }
            func inside(_ q: Vec2) -> Bool { e == 0 ? q.x >= x0 : (e == 1 ? q.x <= x1 : (e == 2 ? q.y >= y0 : q.y <= y1)) }
            func cross(_ a: Vec2, _ b: Vec2) -> Vec2 {
                let t = e == 0 ? (x0 - a.x) / (b.x - a.x) : (e == 1 ? (x1 - a.x) / (b.x - a.x) : (e == 2 ? (y0 - a.y) / (b.y - a.y) : (y1 - a.y) / (b.y - a.y)))
                return Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
            }
            var o: [Vec2] = []
            o.reserveCapacity(p.count + 4)
            var pr = p[p.count - 1]
            var prIn = inside(pr)
            for q in p {
                let qi = inside(q)
                if qi {
                    if !prIn { o.append(cross(pr, q)) }
                    o.append(q)
                } else if prIn {
                    o.append(cross(pr, q))
                }
                pr = q
                prIn = qi
            }
            p = o
        }
        return p
    }
}

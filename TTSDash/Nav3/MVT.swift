import Foundation

/// Mot net ban do da giai ma: loai (trung RoadClass cua board: 0 hem, 1 nho, 2 vua, 3 lon, 4 quoc lo, 8 nuoc, 9 cong vien) + diem (kinh do, vi do).
struct TileShape {
    var cls: UInt8
    var lon: [Double], lat: [Double]
    var minLon = 0.0, maxLon = 0.0, minLat = 0.0, maxLat = 0.0

    init(cls: UInt8, lon: [Double], lat: [Double]) {
        self.cls = cls; self.lon = lon; self.lat = lat
        minLon = lon.min() ?? 0; maxLon = lon.max() ?? 0
        minLat = lat.min() ?? 0; maxLat = lat.max() ?? 0
    }
    var isArea: Bool { cls >= 8 }
}

struct TileID: Hashable {
    var x: Int, y: Int
    var z = 14                              // OpenFreeMap 14; VIETMAP 15 (hem nho chi co o muc 15)
    private var n: Double { Double(1 << z) }

    static func containing(lat: Double, lon: Double, z: Int = 14) -> TileID {
        let n = Double(1 << z)
        let la = max(-85.05, min(85.05, lat)) * .pi / 180
        let fx = (lon + 180) / 360 * n, fy = (1 - log(tan(la) + 1 / cos(la)) / .pi) / 2 * n
        return TileID(x: max(0, min(Int(n) - 1, Int(fx.rounded(.down)))), y: max(0, min(Int(n) - 1, Int(fy.rounded(.down)))), z: z)
    }
    /// Goc tren trai cua o (kinh do, vi do); px, py: vi tri trong o 0...1
    func lonLat(_ px: Double, _ py: Double) -> (Double, Double) {
        let lon = (Double(x) + px) / n * 360 - 180
        let m = Double.pi * (1 - 2 * (Double(y) + py) / n)
        return (lon, atan(sinh(m)) * 180 / .pi)
    }
}

/// Bo doc Mapbox Vector Tile (protobuf) toi thieu. Hai luoc do:
/// - openMapTiles (OpenFreeMap): lop transportation, water, landcover, park
/// - vietmap: lop road, water, landuse (doc tu kieu ban do "tm" cua VIETMAP, 01/2027)
/// Du lieu hong thi dung lai va tra ve phan da doc duoc (khong bao gio sap).
enum MVT {
    struct Reader {
        let b: UnsafeBufferPointer<UInt8>
        var p: Int
        let end: Int
        var ok = true

        mutating func varint() -> UInt64 {
            var v: UInt64 = 0, sh: UInt64 = 0
            while p < end {
                let c = b[p]
                p += 1
                v |= UInt64(c & 0x7F) << sh
                if c < 128 { return v }
                sh += 7
                if sh > 63 { break }
            }
            ok = false
            return 0
        }
        /// Doc 1 truong: (so hieu, kieu, doc con neu la khoi). Truong khong can thi goi skip.
        mutating func field() -> (num: Int, wire: Int)? {
            guard ok, p < end else { return nil }
            let k = varint()
            guard ok, k >> 3 > 0, k >> 3 < 1 << 20 else { ok = false; return nil }
            return (Int(k >> 3), Int(k & 7))
        }
        mutating func block() -> Reader? {
            let n = varint()
            guard ok, n <= UInt64(end - p) else { ok = false; return nil }
            let r = Reader(b: b, p: p, end: p + Int(n))
            p += Int(n)
            return r
        }
        mutating func skip(_ wire: Int) {
            switch wire {
            case 0: _ = varint()
            case 1: p += 8
            case 2: _ = block()
            case 5: p += 4
            default: ok = false
            }
            if p > end { ok = false }
        }
        var data: UnsafeBufferPointer<UInt8> { UnsafeBufferPointer(rebasing: b[p..<max(p, end)]) }
    }

    private enum Value { case str(String), num(Double) }
    enum Schema {
        case openMapTiles, vietmap
        var layers: Set<String> { self == .vietmap ? ["road", "water", "landuse"] : ["transportation", "water", "landcover", "park"] }
    }

    /// Chi giu cac lop can ve. O giua Ha Noi 671 KB (hang nghin quan xa, so nha) con ~60 KB: do ton cho tren may, lan sau giai ma nhanh hon.
    static func strip(_ d: Data, _ schema: Schema = .openMapTiles) -> Data {
        let layers = schema.layers
        var out = Data()
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b = raw.bindMemory(to: UInt8.self)
            var r = Reader(b: b, p: 0, end: b.count)
            while r.p < r.end {
                let from = r.p
                guard let f = r.field() else { break }
                guard f.num == 3, f.wire == 2 else { r.skip(f.wire); continue }
                guard var l = r.block() else { break }
                var name = ""
                while let g = l.field() {
                    if g.num == 1, g.wire == 2 { if let s = l.block() { name = String(decoding: s.data, as: UTF8.self) }; break }
                    l.skip(g.wire)
                }
                if layers.contains(name) { out.append(contentsOf: b[from..<r.p]) }
            }
        }
        return out
    }

    static func decode(_ d: Data, tile: TileID, _ schema: Schema = .openMapTiles) -> [TileShape] {
        var out: [TileShape] = []
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b = raw.bindMemory(to: UInt8.self)
            var r = Reader(b: b, p: 0, end: b.count)
            while let f = r.field() {
                if f.num == 3, f.wire == 2 {
                    guard let l = r.block() else { break }
                    layer(l, schema, tile: tile, out: &out)
                } else {
                    r.skip(f.wire)
                }
            }
        }
        return out
    }

    private static func layer(_ r0: Reader, _ schema: Schema, tile: TileID, out: inout [TileShape]) {
        // Luot 1: ten lop (de bo qua nhanh cac lop khong can), khoa, gia tri, extent
        var r = r0
        var name = ""
        var extent = 4096.0
        var keys: [String] = [], values: [Value] = []
        var feats: [Reader] = []
        while let f = r.field() {
            switch (f.num, f.wire) {
            case (1, 2):
                guard let s = r.block() else { return }
                name = String(decoding: s.data, as: UTF8.self)
                if !schema.layers.contains(name) { return }
            case (2, 2):
                guard let s = r.block() else { return }
                feats.append(s)
            case (3, 2):
                guard let s = r.block() else { return }
                keys.append(String(decoding: s.data, as: UTF8.self))
            case (4, 2):
                guard let s = r.block() else { return }
                values.append(value(s))
            case (5, 0):
                extent = Double(max(1, r.varint()))
            default:
                r.skip(f.wire)
            }
            if !r.ok { return }
        }
        guard !name.isEmpty else { return }
        for f in feats { feature(f, layer: name, keys: keys, values: values, extent: extent, tile: tile, out: &out) }
    }

    private static func value(_ r0: Reader) -> Value {
        var r = r0
        while let f = r.field() {
            switch (f.num, f.wire) {
            case (1, 2):
                guard let s = r.block() else { return .num(0) }
                return .str(String(decoding: s.data, as: UTF8.self))
            case (4, 0), (5, 0), (7, 0): return .num(Double(r.varint() & 0xFFFF_FFFF))
            default: r.skip(f.wire)
            }
        }
        return .num(0)
    }

    private static func feature(_ r0: Reader, layer: String, keys: [String], values: [Value], extent: Double, tile: TileID, out: inout [TileShape]) {
        var r = r0
        var type = 0
        var tags: Reader?, geom: Reader?
        while let f = r.field() {
            switch (f.num, f.wire) {
            case (2, 2): tags = r.block()
            case (3, 0): type = Int(r.varint() & 0xFF)
            case (4, 2): geom = r.block()
            default: r.skip(f.wire)
            }
            if !r.ok { return }
        }
        guard var g = geom else { return }
        var cls = "", sub = "", service = "", ramp = false, brunnel = 0.0
        if var t = tags {
            while t.p < t.end {
                let k = Int(truncatingIfNeeded: t.varint()), v = Int(truncatingIfNeeded: t.varint())
                guard t.ok, k >= 0, k < keys.count, v >= 0, v < values.count else { break }
                switch (keys[k], values[v]) {
                case ("class", .str(let s)): cls = s
                case ("subclass", .str(let s)): sub = s
                case ("service", .str(let s)): service = s
                case ("ramp", .num(let n)): ramp = n != 0
                case ("brunnel", .num(let n)): brunnel = n           // VIETMAP: 1 cau, 2 ham, 9 dang thi cong
                default: break
                }
            }
        }
        var code: UInt8
        var minArea = 150.0                 // m2
        if layer == "transportation" {
            guard type == 2, let c = roadClass(cls, sub, service, ramp) else { return }
            code = c
        } else if layer == "road" {
            guard type == 2, brunnel != 9, let c = vietmapRoad(cls, ramp) else { return }
            code = c
        } else {
            guard type == 3 else { return }
            if layer == "water" {
                if cls == "swimming_pool" { return }
                code = 8
            } else if layer == "landuse" {
                guard ["wood", "national_park", "park", "grass", "theme_park"].contains(cls) else { return }
                code = 9
                minArea = cls == "grass" ? 4000 : 500
            } else if layer == "park" {
                if cls == "aboriginal_lands" { return }
                code = 9
            } else {
                guard cls == "wood" || cls == "grass" else { return }
                code = 9
                // Dai co giua duong, bon hoa: nhieu vo ke ma chi lam roi ban do, chi giu bai that su lon
                minArea = ["park", "garden", "recreation_ground", "village_green", "golf_course", "wood", "forest"].contains(sub) ? 500 : 4000
            }
        }

        // Hinh hoc: lenh (id | so lan << 3), toa do cong don zigzag
        var x = 0, y = 0
        var ring: [(Double, Double)] = []
        var rings: [[(Double, Double)]] = []
        func flush() {
            if ring.count >= (type == 3 ? 3 : 2) { rings.append(ring) }
            ring = []
        }
        func zz(_ v: UInt64) -> Int { let u = UInt32(truncatingIfNeeded: v); return Int(Int32(bitPattern: (u >> 1) ^ (~(u & 1) &+ 1))) }
        while g.p < g.end {
            let c = g.varint()
            guard g.ok else { break }
            let id = c & 7
            var n = Int(truncatingIfNeeded: c >> 3)
            if id == 7 { flush(); continue }
            guard id == 1 || id == 2, n >= 0, n <= g.end - g.p + 1 else { break }
            while n > 0 {
                n -= 1
                x &+= zz(g.varint()); y &+= zz(g.varint())
                guard g.ok, abs(x) < 1 << 24, abs(y) < 1 << 24 else { return }
                if id == 1 { flush() }
                ring.append((Double(x) / extent, Double(y) / extent))
            }
        }
        flush()

        if type == 2 {
            for l in rings {
                for seg in clipLine(l) { emit(code, seg, tile, &out) }
            }
            return
        }
        // Da giac: vong ngoai co dien tich duong (theo he truc y huong xuong cua MVT), vong trong (dao, lo) am. Noi lo vao vong ngoai bang mot
        // "cau" di roi ve cung duong: to theo luat chan / le thi cau tu triet tieu.
        let side = 40_075_017.0 / Double(1 << tile.z) * cos(tile.lonLat(0.5, 0.5).1 * .pi / 180), unit = side * side        // canh o (m)
        var outer: [(Double, Double)] = []
        func done() {
            if outer.count >= 3 {
                let c = clipPoly(outer)
                if c.count >= 3 { emit(code, c, tile, &out) }
            }
            outer = []
        }
        var small = false
        for l in rings {
            let a = area(l)
            if a > 0 || (outer.isEmpty && !small) {
                done()
                small = abs(a) * unit < minArea
                if !small { outer = l }
            } else if small {
                continue                    // lo ben trong mot manh da bo
            } else if abs(a) * unit > 1700, let f = outer.first, let h = l.first {       // lo > 1700 m2
                outer.append(f)
                outer.append(contentsOf: l)
                outer.append(h)
            }
        }
        done()
    }

    private static func emit(_ cls: UInt8, _ p: [(Double, Double)], _ tile: TileID, _ out: inout [TileShape]) {
        var lon: [Double] = [], lat: [Double] = []
        lon.reserveCapacity(p.count); lat.reserveCapacity(p.count)
        for q in p {
            let g = tile.lonLat(q.0, q.1)
            lon.append(g.0); lat.append(g.1)
        }
        out.append(TileShape(cls: cls, lon: lon, lat: lat))
    }

    /// Loai duong OpenMapTiles -> cap duong cua board; nil = khong ve.
    static func roadClass(_ cls: String, _ sub: String, _ service: String, _ ramp: Bool) -> UInt8? {
        switch cls {
        case "motorway", "trunk": return ramp ? 3 : 4
        case "primary", "secondary": return ramp ? 2 : 3
        case "tertiary": return 2
        case "minor", "busway": return 1
        case "service": return service == "parking_aisle" || service == "driveway" || service == "drive-through" ? nil : 0
        case "track": return 0
        case "path": return sub == "path" || sub == "pedestrian" || sub.isEmpty ? 0 : nil     // bo via he, bac thang, duong xe dap rieng
        default: return nil                                                                    // duong sat, pha, duong dang thi cong...
        }
    }

    /// Lop "road" cua VIETMAP. "path" la hem nho (rat nhieu trong pho), xe may di duoc.
    static func vietmapRoad(_ cls: String, _ ramp: Bool) -> UInt8? {
        switch cls {
        case "motorway", "trunk": return ramp ? 3 : 4
        case "primary", "secondary": return ramp ? 2 : 3
        case "tertiary": return 2
        case "minor": return 1
        case "path", "pedestrian": return 0
        default: return nil                 // pha, duong dang thi cong (*_construction)
        }
    }

    private static func area(_ p: [(Double, Double)]) -> Double {
        var a = 0.0, q = p[p.count - 1]
        for r in p { a += q.0 * r.1 - r.0 * q.1; q = r }
        return a / 2
    }

    /// Cat theo dung bien o (du lieu MVT thua ra ngoai mot dai dem, de nguyen thi hai o canh nhau ve trung).
    static func clipLine(_ p: [(Double, Double)]) -> [[(Double, Double)]] {
        var out: [[(Double, Double)]] = [], cur: [(Double, Double)] = []
        for i in 0..<(p.count - 1) {
            guard let (a, b, full) = clipSeg(p[i], p[i + 1], 0, 0, 1, 1) else {
                if cur.count > 1 { out.append(cur) }
                cur = []
                continue
            }
            if cur.isEmpty { cur.append(a) }
            cur.append(b)
            if !full {                          // doan ra khoi o: ngat net
                if cur.count > 1 { out.append(cur) }
                cur = []
            }
        }
        if cur.count > 1 { out.append(cur) }
        return out
    }
    /// Liang-Barsky. full = dau cuoi khong bi cat.
    static func clipSeg(_ a: (Double, Double), _ b: (Double, Double), _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double)
        -> ((Double, Double), (Double, Double), Bool)? {
        let dx = b.0 - a.0, dy = b.1 - a.1
        var t0 = 0.0, t1 = 1.0
        for (p, q) in [(-dx, a.0 - x0), (dx, x1 - a.0), (-dy, a.1 - y0), (dy, y1 - a.1)] {
            if p == 0 {
                if q < 0 { return nil }
            } else {
                let t = q / p
                if p < 0 { if t > t1 { return nil }; if t > t0 { t0 = t } }
                else { if t < t0 { return nil }; if t < t1 { t1 = t } }
            }
        }
        if t1 - t0 <= 0 { return nil }
        return ((a.0 + dx * t0, a.1 + dy * t0), t1 >= 1 ? b : (a.0 + dx * t1, a.1 + dy * t1), t1 >= 1)
    }
    private static func clipPoly(_ p: [(Double, Double)]) -> [(Double, Double)] {
        // chom ra 0,0008 o (~2 m) de khong ho khe giua hai o canh nhau
        CellBuilder.clipPolygon(p.map { Vec2($0.0, $0.1) }, 0, 0, 1.0008, 1.0008).map { ($0.x, $0.y) }
    }
}

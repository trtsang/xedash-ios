import Foundation

// GIAO THUC BAN DO 3 (firmware v0.31+): dien thoai gui CA TUYEN + duong xa quanh tuyen xuong board mot lan, sau do moi lan GPS chi gui 1 goi
// 25 byte. Board tu tinh vi tri, tu ve 30 hinh/giay va tu dem khoang cach toi cho re. Mo ta day du: firmware src/nav3/store.h.
// Moi file trong thu muc Nav3/ la logic thuan, khong dung CoreLocation / UIKit, nen bien dich va kiem tra duoc tren Linux.

/// Ma cho re gui cho board. 0...7 trung voi `Turn` cu.
enum NavTurn: UInt8 {
    case none = 0            // khong phai cho re: chi bao "tu day duong co ten nay"
    case straight = 1, left, right, slightLeft, slightRight, uTurn, arrive
    case sharpLeft = 8, sharpRight, keepLeft, keepRight, roundabout, uTurnRight, arriveLeft, arriveRight

    var isArrive: Bool { self == .arrive || self == .arriveLeft || self == .arriveRight }
}

/// Bo ghi little-endian + varint zigzag + CRC cuoi khoi.
struct Nav3Writer {
    private(set) var bytes: [UInt8] = []
    init(reserve n: Int = 0) { if n > 0 { bytes.reserveCapacity(n) } }

    mutating func u8(_ v: Int) { bytes.append(UInt8(truncatingIfNeeded: v)) }
    mutating func u16(_ v: Int) { u8(v); u8(v >> 8) }
    mutating func u32(_ v: Int) { u16(v); u16(v >> 16) }
    mutating func raw(_ d: [UInt8]) { bytes.append(contentsOf: d) }
    mutating func zigzag(_ v: Int) {
        let s = Int32(clamping: v)
        var u = UInt32(bitPattern: (s << 1) ^ (s >> 31))
        while u > 127 {
            bytes.append(UInt8(truncatingIfNeeded: u & 127) | 128)
            u >>= 7
        }
        bytes.append(UInt8(truncatingIfNeeded: u))
    }
    mutating func seal() { u16(Int(Nav3Wire.crc16(bytes))) }
}

enum Nav3Wire {
    static let opSession: UInt8 = 0x20, opRoute: UInt8 = 0x21, opTile: UInt8 = 0x22, opDrop: UInt8 = 0x23, opFix: UInt8 = 0x24
    static let slots = 64

    /// CRC-16/CCITT-FALSE
    static func crc16(_ d: [UInt8]) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for b in d {
            c ^= UInt16(b) << 8
            for _ in 0..<8 { c = (c & 0x8000) != 0 ? (c << 1) ^ 0x1021 : c << 1 }
        }
        return c
    }

    static func session(_ id: UInt8, frame: EnuFrame) -> [UInt8] {
        var w = Nav3Writer(reserve: 10)
        w.u8(Int(opSession)); w.u8(Int(id))
        w.u32(Int((frame.lat0 * 1e7).rounded())); w.u32(Int((frame.lon0 * 1e7).rounded()))
        return w.bytes
    }

    /// Cat mot khoi thanh cac goi [head..., phan, soPhan, du lieu]; moi phan (tru phan cuoi) dai bang nhau. nil neu qua 255 phan.
    static func split(_ blob: [UInt8], head: [UInt8], maxWrite: Int) -> [[UInt8]]? {
        let room = max(1, min(maxWrite, 244) - head.count - 2)
        let n = max(1, (blob.count + room - 1) / room)
        guard n <= 255 else { return nil }
        var out: [[UInt8]] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            var p = head
            p.reserveCapacity(head.count + 2 + room)
            p.append(UInt8(i)); p.append(UInt8(n))
            p.append(contentsOf: blob[(i * room)..<min(blob.count, (i + 1) * room)])
            out.append(p)
        }
        return out
    }

    static func route(session: UInt8, id: UInt8, blob: [UInt8], maxWrite: Int) -> [[UInt8]]? {
        split(blob, head: [opRoute, session, id], maxWrite: maxWrite)
    }
    static func tile(session: UInt8, slot: UInt8, gen: UInt8, blob: [UInt8], maxWrite: Int) -> [[UInt8]]? {
        split(blob, head: [opTile, session, slot, gen], maxWrite: maxWrite)
    }
}

/// He toa do phang quanh diem goc cua phien: x = Dong, y = Bac (met).
struct EnuFrame: Equatable {
    let lat0: Double, lon0: Double
    let kx: Double, ky: Double

    init(lat: Double, lon: Double) {
        lat0 = (lat * 1e7).rounded() / 1e7      // dung gia tri board nhan duoc (1e-7 do)
        lon0 = (lon * 1e7).rounded() / 1e7
        let p = lat0 * .pi / 180
        ky = 111_132.954 - 559.822 * cos(2 * p) + 1.175 * cos(4 * p)
        kx = max(1, 111_412.84 * cos(p) - 93.5 * cos(3 * p) + 0.118 * cos(5 * p))
    }
    @inline(__always) func x(_ lon: Double) -> Double { (lon - lon0) * kx }
    @inline(__always) func y(_ lat: Double) -> Double { (lat - lat0) * ky }
    func lon(_ x: Double) -> Double { lon0 + x / kx }
    func lat(_ y: Double) -> Double { lat0 + y / ky }
}

struct Nav3Fix {
    static let onRoute = 0x01, hasCourse = 0x02, hasSpeed = 0x04, simulated = 0x08, noGps = 0x10, rerouting = 0x20, arrived = 0x40, offRoute = 0x80

    var flags = 0
    var routeId: UInt8 = 0
    var x = 0.0, y = 0.0        // m
    var s = 0.0                 // m
    var speed = 0.0             // m/s
    var course = 0.0            // do
    var accuracy = 0.0, offset = 0.0
    /// Thoi diem vi tri nay dung (dong ho cua `now` truyen vao encode), de tinh tuoi DUNG LUC GHI goi.
    var validAt = 0.0

    /// lead: cong them vao tuoi du lieu (bu phan tre ben trong bo dinh vi cua iPhone ma timestamp khong cho biet).
    func encode(session: UInt8, seq: UInt8, now: Double, lead: Double) -> [UInt8] {
        func c(_ v: Double, _ lo: Double, _ hi: Double) -> Int { v.isFinite ? Int(max(lo, min(hi, v)).rounded()) : Int(lo) }
        var w = Nav3Writer(reserve: 25)
        w.u8(Int(Nav3Wire.opFix)); w.u8(Int(session)); w.u8(Int(seq)); w.u8(flags); w.u8(Int(routeId))
        w.u16(c((now - validAt + lead) * 1000, 0, 65_000))
        w.u32(c(x * 10, -2e9, 2e9)); w.u32(c(y * 10, -2e9, 2e9)); w.u32(c(s * 10, 0, 4e9))
        w.u16(c(speed * 100, 0, 65_535))
        var h = course.isFinite ? course.truncatingRemainder(dividingBy: 360) : 0
        if h < 0 { h += 360 }
        w.u16(c(h * 10, 0, 3599)); w.u8(c(accuracy, 0, 255)); w.u8(c(offset, 0, 255))
        return w.bytes
    }
}

// MARK: - Hinh hoc dung chung

struct Vec2 {
    var x: Double, y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

enum Poly {
    /// Douglas-Peucker khong de quy; giu diem dau, cuoi va cac diem bat buoc. Tra ve chi so cac diem giu lai (tang dan).
    static func simplify(_ p: [Vec2], tol: Double, keep forced: [Int] = []) -> [Int] {
        let n = p.count
        guard n > 2 else { return Array(0..<n) }
        var keep = [Bool](repeating: false, count: n)
        keep[0] = true
        keep[n - 1] = true
        var anchors = [0]
        for f in forced.sorted() where f > 0 && f < n - 1 && !keep[f] {
            keep[f] = true
            anchors.append(f)
        }
        anchors.append(n - 1)
        let tol2 = tol * tol
        var stack: [(Int, Int)] = []
        for k in 0..<(anchors.count - 1) { stack.append((anchors[k], anchors[k + 1])) }
        while let (lo, hi) = stack.popLast() {
            if hi - lo < 2 { continue }
            let a = p[lo], vx = p[hi].x - a.x, vy = p[hi].y - a.y
            let l2 = vx * vx + vy * vy
            var best = tol2, idx = -1
            for i in (lo + 1)..<hi {
                let px = p[i].x - a.x, py = p[i].y - a.y
                var t = l2 > 0 ? (px * vx + py * vy) / l2 : 0
                t = max(0, min(1, t))
                let ex = px - t * vx, ey = py - t * vy
                let d = ex * ex + ey * ey
                if d > best { best = d; idx = i }
            }
            if idx >= 0 {
                keep[idx] = true
                stack.append((lo, idx))
                stack.append((idx, hi))
            }
        }
        return (0..<n).filter { keep[$0] }
    }

    /// Goc lech (do) tu huong a sang huong b, trong (-180, 180]; duong = sang phai.
    static func turn(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }
    static func bearing(_ a: Vec2, _ b: Vec2) -> Double {
        let d = atan2(b.x - a.x, b.y - a.y) * 180 / .pi
        return d < 0 ? d + 360 : d
    }
    static func dist(_ a: Vec2, _ b: Vec2) -> Double { let x = a.x - b.x, y = a.y - b.y; return (x * x + y * y).squareRoot() }
}

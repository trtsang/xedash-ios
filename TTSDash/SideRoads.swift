import CoreLocation
import Foundation

/// Duong nhanh quanh tuyen: tai tu OpenStreetMap (Overpass API) quanh vi tri xe, luu tam trong bo nho.
/// Co mang thi board ve them cac ngo re mo mo; mat mang thi chi ve tuyen chinh.
final class SideRoadStore {
    private let lock = NSLock()
    private var ways: [[CLLocationCoordinate2D]] = []
    private var center: CLLocationCoordinate2D?
    private var loading = false
    private var lastLoad = Date.distantPast
    private var failedAt = Date.distantPast
    private let radius = 600.0
    private(set) var lastError = ""

    var count: Int { lock.lock(); defer { lock.unlock() }; return ways.count }

    /// Goi moi giay: tai lai khi xe di xa tam da tai > 250 m hoac sau 5 phut. Khong chan.
    func ensureLoaded(near c: CLLocationCoordinate2D) {
        lock.lock()
        let skip = loading || Date().timeIntervalSince(failedAt) < 30
            || (center.map { Geo.distance($0, c) < 250 } ?? false) && Date().timeIntervalSince(lastLoad) < 300
        if !skip { loading = true }
        lock.unlock()
        if skip { return }
        let r = radius
        Task {
            let (result, err) = await SideRoadStore.fetch(around: c, radius: r)
            self.lock.lock()
            self.loading = false
            if let w = result {
                self.ways = w
                self.center = c
                self.lastLoad = Date()
                self.lastError = ""
            } else {
                self.failedAt = Date()
                self.lastError = err
            }
            self.lock.unlock()
        }
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        ways = []
        center = nil
        lastLoad = .distantPast
        failedAt = .distantPast
    }

    private static let servers = [
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
    ]

    private static func fetch(around c: CLLocationCoordinate2D, radius: Double) async -> ([[CLLocationCoordinate2D]]?, String) {
        let classes = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"
        let q = "[out:json][timeout:15];way[\"highway\"~\"^(\(classes))$\"](around:\(Int(radius)),\(c.latitude),\(c.longitude));out geom qt 1500;"
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: allowed) ?? q)).data(using: .utf8)
        var lastErr = "khong co mang"
        for server in servers {
            guard let url = URL(string: server) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 14)
            req.httpMethod = "POST"
            req.setValue("TTSDash/0.5 (xe dien, man hinh phu)", forHTTPHeaderField: "User-Agent")
            req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.httpBody = body
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else { lastErr = "HTTP \(code)"; continue }
                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let els = root["elements"] as? [[String: Any]] else { lastErr = "du lieu la"; continue }
                var out: [[CLLocationCoordinate2D]] = []
                for e in els {
                    guard let g = e["geometry"] as? [[String: Double]], g.count >= 2 else { continue }
                    let pts = g.compactMap { p -> CLLocationCoordinate2D? in
                        guard let la = p["lat"], let lo = p["lon"] else { return nil }
                        return CLLocationCoordinate2D(latitude: la, longitude: lo)
                    }
                    if pts.count >= 2 { out.append(pts) }
                }
                return (out, "")
            } catch {
                lastErr = error.localizedDescription
            }
        }
        return (nil, lastErr)
    }

    // MARK: Goi 0x03

    /// Doi duong nhanh sang toa do met (goc = xe, +y = huong xe di, +x = ben phai), cat theo khung ban do, rut gon,
    /// roi chia thanh cac goi 0x03: [03, co (bit0 = dau, bit1 = cuoi), so doan, (so diem, (x,y) int16 x N)...].
    func packets(at c: CLLocationCoordinate2D, heading: Double, range: Double, maxWrite: Int) -> [Data] {
        lock.lock()
        let ways = self.ways
        lock.unlock()
        guard !ways.isEmpty else { return [] }
        let th = heading * .pi / 180
        let cs = cos(th), sn = sin(th)
        let kx = cos(c.latitude * .pi / 180) * 111_320.0
        let xmax = range * 2.2, ymin = -range * 0.45, ymax = range * 1.15

        var runs: [(pts: [(Double, Double)], score: Double)] = []
        for way in ways {
            let local = way.map { p -> (Double, Double) in
                let dx = (p.longitude - c.longitude) * kx
                let dy = (p.latitude - c.latitude) * 110_540.0
                return (dx * cs - dy * sn, dx * sn + dy * cs)
            }
            var cur: [(Double, Double)] = []
            func flush() {
                if cur.count >= 2 { runs.append((cur, 0)) }
                cur = []
            }
            for i in 1..<local.count {
                guard let (a, b) = SideRoadStore.clip(local[i - 1], local[i], xmax: xmax, ymin: ymin, ymax: ymax) else {
                    flush()
                    continue
                }
                if let last = cur.last, abs(last.0 - a.0) < 0.01, abs(last.1 - a.1) < 0.01 {
                    cur.append(b)
                } else {
                    flush()
                    cur = [a, b]
                }
            }
            flush()
        }
        // rut gon, bo doan qua ngan, uu tien doan gan phan giua man hinh
        var items: [(pts: [(Int, Int)], score: Double)] = []
        for r in runs {
            let idx = RoutePlan.simplify(r.pts, forced: [], tol: 3.0)
            let pts = idx.map { (Int(r.pts[$0].0.rounded()), Int(r.pts[$0].1.rounded())) }
            var len = 0.0
            for k in 1..<r.pts.count { len += hypot(r.pts[k].0 - r.pts[k - 1].0, r.pts[k].1 - r.pts[k - 1].1) }
            if len < 25 || pts.count < 2 { continue }
            let cx = 0.0, cy = range * 0.4
            let dmin = r.pts.map { hypot($0.0 - cx, $0.1 - cy) }.min() ?? 0
            items.append((pts, dmin))
        }
        items.sort { $0.score < $1.score }

        var chosen: [[(Int, Int)]] = []
        var total = 0
        for it in items {
            if chosen.count >= 32 { break }
            let p = it.pts.count > 14 ? Array(it.pts.prefix(14)) : it.pts
            if total + p.count > 200 { continue }
            chosen.append(p)
            total += p.count
        }

        let limit = max(60, min(maxWrite, 240))
        var chunks: [[[(Int, Int)]]] = []
        var cur: [[(Int, Int)]] = []
        var size = 3
        for p in chosen {
            let sz = 1 + 4 * p.count
            if size + sz > limit && !cur.isEmpty {
                chunks.append(cur)
                cur = []
                size = 3
            }
            cur.append(p)
            size += sz
        }
        if !cur.isEmpty { chunks.append(cur) }
        if chunks.isEmpty { chunks = [[]] }

        func le16(_ v: Int) -> [UInt8] {
            let u = UInt16(bitPattern: Int16(clamping: v))
            return [UInt8(u & 0xFF), UInt8(u >> 8)]
        }
        return chunks.enumerated().map { (i, ch) in
            var d = Data([0x03, (i == 0 ? 1 : 0) | (i == chunks.count - 1 ? 2 : 0), UInt8(ch.count)])
            for p in ch {
                d.append(UInt8(p.count))
                for (x, y) in p {
                    d.append(contentsOf: le16(x))
                    d.append(contentsOf: le16(y))
                }
            }
            return d
        }
    }

    /// Cat doan thang a-b theo hinh chu nhat (Liang-Barsky).
    private static func clip(_ a: (Double, Double), _ b: (Double, Double), xmax: Double, ymin: Double, ymax: Double)
        -> ((Double, Double), (Double, Double))? {
        var t0 = 0.0, t1 = 1.0
        let dx = b.0 - a.0, dy = b.1 - a.1
        let p = [-dx, dx, -dy, dy]
        let q = [a.0 + xmax, xmax - a.0, a.1 - ymin, ymax - a.1]
        for i in 0..<4 {
            if p[i] == 0 {
                if q[i] < 0 { return nil }
            } else {
                let t = q[i] / p[i]
                if p[i] < 0 { if t > t1 { return nil }; if t > t0 { t0 = t } }
                else { if t < t0 { return nil }; if t < t1 { t1 = t } }
            }
        }
        return ((a.0 + t0 * dx, a.1 + t0 * dy), (a.0 + t1 * dx, a.1 + t1 * dy))
    }
}

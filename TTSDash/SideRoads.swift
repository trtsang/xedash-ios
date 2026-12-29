import CoreLocation
import Foundation
import UIKit

/// Ket qua chon loc duong nhanh / ho quanh mot "diem neo" (vi tri + huong + tam nhin luc chon).
/// Toa do (met) nam trong he toa do xe LUC CHON; muon ve luc khac thi chieu sang vi tri/huong hien tai bang
/// `SideRoadStore.project` (vai tram diem, rat re). Phan ton cong (quet hang nghin duong OSM) chi lam ~1 lan/giay.
struct SideSelection {
    let anchor: CLLocationCoordinate2D
    let heading: Double
    let range: Double
    let generation: Int
    let roads: [[(Double, Double)]]
    let waters: [[(Double, Double)]]
    let createdAt: Date
    var serial = 0   // Navigator danh so moi lan chon (de biet tap nao da gui cho board o giao thuc 2)

    func withSerial(_ n: Int) -> SideSelection {
        var c = self
        c.serial = n
        return c
    }
}

/// Phep bien doi tu he toa do xe luc neo (A) sang he toa do xe hien tai (C):
/// x' = x cosD + y sinD + tx,  y' = -x sinD + y cosD + ty,  D = huongNeo - huongHienTai.
/// (tx, ty) la vi tri diem neo nhin tu xe hien tai (met). Xe di thang them m met -> ty = -m.
struct FrameDelta {
    let tx: Double
    let ty: Double
    let cosD: Double
    let sinD: Double
    let deg: Double   // D, do, chuan hoa ve (-180, 180]

    init(anchor a: CLLocationCoordinate2D, anchorHeading ha: Double, current c: CLLocationCoordinate2D, currentHeading hc: Double) {
        let kx = cos(c.latitude * .pi / 180) * 111_320.0
        let dE = (a.longitude - c.longitude) * kx
        let dN = (a.latitude - c.latitude) * 110_540.0
        let th = hc * .pi / 180
        let cs = cos(th), sn = sin(th)
        tx = dE * cs - dN * sn
        ty = dE * sn + dN * cs
        var d = (ha - hc).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        deg = d
        let r = d * .pi / 180
        cosD = cos(r)
        sinD = sin(r)
    }

    @inline(__always) func apply(_ p: (Double, Double)) -> (Double, Double) {
        (p.0 * cosD + p.1 * sinD + tx, -p.0 * sinD + p.1 * cosD + ty)
    }
}

/// Du lieu quanh xe tu OpenStreetMap (Overpass API): duong nhanh va ho / mat nuoc, luu tam trong bo nho.
/// Co mang thi board ve them ngo re mo mo va ho nuoc; mat mang thi chi ve tuyen chinh.
final class SideRoadStore {
    private let lock = NSLock()
    struct RoadWay {
        let pts: [CLLocationCoordinate2D]
        let weight: Double
        // Khung bao (do): de bo qua nhanh cac duong o xa xe, khong phai doi toa do + cat tung doan 10 lan/giay
        let minLat: Double, maxLat: Double, minLon: Double, maxLon: Double

        init(pts: [CLLocationCoordinate2D], weight: Double) {
            self.pts = pts
            self.weight = weight
            var a = 90.0, b = -90.0, c = 180.0, d = -180.0
            for p in pts {
                if p.latitude < a { a = p.latitude }
                if p.latitude > b { b = p.latitude }
                if p.longitude < c { c = p.longitude }
                if p.longitude > d { d = p.longitude }
            }
            minLat = a; maxLat = b; minLon = c; maxLon = d
        }
    }
    private var ways: [RoadWay] = []
    private var waters: [[CLLocationCoordinate2D]] = []
    private var center: CLLocationCoordinate2D?
    private var loading = false
    private var lastLoad = Date.distantPast
    private var failedAt = Date.distantPast
    private var failStreak = 0   // so lan tai loi lien tiep (tang thoi gian cho de khong don dap may chu Overpass mien phi)
    private let radius = 650.0
    private(set) var lastError = ""
    private(set) var generation = 0   // tang moi lan tai thanh cong
    // Thong ke de ghi nhat ky chan doan (tai OSM that bai bao nhieu lan, lan thanh cong gan nhat cach day bao lau)
    private var okCount = 0
    private var failCount = 0
    private var lastOKAt = Date.distantPast
    private var lastLoadMs = 0
    private var bgId = UIBackgroundTaskIdentifier.invalid

    /// Du lieu dang dung (de Dev mode ve chong len ban do dien thoai doi chieu).
    func snapshot(limit: Int = 500) -> (roads: [[CLLocationCoordinate2D]], waters: [[CLLocationCoordinate2D]]) {
        lock.lock(); defer { lock.unlock() }
        return (ways.prefix(limit).map { $0.pts }, Array(waters.prefix(60)))
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return ways.count }
    var waterCount: Int { lock.lock(); defer { lock.unlock() }; return waters.count }

    /// Mot dong thong ke cho nhat ky: so lan tai OSM thanh cong / that bai, lan thanh cong cuoi cach day bao lau.
    func statLine() -> String {
        lock.lock(); defer { lock.unlock() }
        let ago = lastOKAt == .distantPast ? -1 : Int(Date().timeIntervalSince(lastOKAt))
        return "OSM \(okCount) lần tải được, \(failCount) lần lỗi, lần cuối được cách \(ago) s (\(lastLoadMs) ms), \(ways.count) đường"
    }

    private func beginBG() {
        lock.lock()
        let need = bgId == .invalid
        lock.unlock()
        guard need else { return }
        let id = UIApplication.shared.beginBackgroundTask(withName: "osm") { [weak self] in self?.endBG() }
        lock.lock(); bgId = id; lock.unlock()
    }

    private func endBG() {
        lock.lock()
        let id = bgId
        bgId = .invalid
        lock.unlock()
        if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
    }

    /// Goi thuong xuyen: tai lai khi xe di xa tam da tai > 300 m hoac sau 5 phut. Khong chan.
    func ensureLoaded(near c: CLLocationCoordinate2D) {
        lock.lock()
        // Tai lai khi xe di xa tam > 300 m (ban kinh 650 m nen phia truoc luon con >= 350 m du lieu): it goi may chu hon, it bi gioi han toc do
        let fresh = (center.map { Geo.distance($0, c) < 300 } ?? false) && Date().timeIntervalSince(lastLoad) < 300
        let backoff = failStreak == 0 ? 0.0 : min(30.0, 5.0 * Double(1 << min(failStreak - 1, 3)))   // 5, 10, 20, 30 s
        let skip = loading || Date().timeIntervalSince(failedAt) < backoff || fresh
        if !skip { loading = true }
        lock.unlock()
        if skip { return }
        beginBG()   // dang tai do thi xin iOS them thoi gian chay nen de khong bi cat giua chung
        let r = radius
        Task {
            let t0 = Date()
            // Chua co du lieu nao: thu nap tu bo nho dem tren dia de co duong ngay (van tai moi ben duoi)
            self.lock.lock(); let empty = self.ways.isEmpty && self.waters.isEmpty; self.lock.unlock()
            if empty, let cached = SideRoadStore.loadCache(near: c) {
                self.lock.lock()
                self.ways = cached.roads
                self.waters = cached.waters
                self.center = cached.center
                self.generation += 1
                self.lock.unlock()
                AppLog.shared.add("DUONG", "Nạp từ bộ nhớ đệm: \(cached.roads.count) đường, \(cached.waters.count) vùng nước")
            }
            let res = await SideRoadStore.fetch(around: c, radius: r)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            self.lock.lock()
            self.loading = false
            if let w = res.roads {
                // May chu tra ve RONG trong khi truoc do co du lieu o gan day: coi la loi may chu (qua tai...), giu du lieu cu.
                let nearOld = self.center.map { Geo.distance($0, c) < 500 } ?? false
                if w.isEmpty && res.waters.isEmpty && !self.ways.isEmpty && nearOld {
                    self.failedAt = Date()
                    self.failStreak += 1
                    self.failCount += 1
                    AppLog.shared.add("DUONG", "Overpass \(res.server) trả về rỗng trong khi đang có \(self.ways.count) đường gần đây: giữ dữ liệu cũ")
                } else {
                    self.ways = w
                    self.waters = res.waters
                    self.center = c
                    self.lastLoad = Date()
                    self.lastOKAt = Date()
                    self.lastLoadMs = ms
                    self.okCount += 1
                    self.generation += 1
                    self.lastError = ""
                    self.failStreak = 0
                    if let raw = res.raw { SideRoadStore.saveCache(raw, center: c) }
                    let st = RunState.background ? "chạy nền" : "đang mở"
                    AppLog.shared.add("DUONG", "Tải OSM \(res.server) (\(st)): \(w.count) đường, \(res.waters.count) vùng nước, \(ms) ms")
                }
            } else {
                self.failedAt = Date()
                self.failStreak += 1
                self.failCount += 1
                // Con du lieu cu thi van dung, khong bao loi ra man hinh (chi ghi nhat ky)
                self.lastError = (self.ways.isEmpty && self.waters.isEmpty) ? res.error : ""
                let st = RunState.background ? "chạy nền" : "đang mở"
                AppLog.shared.add("DUONG", "Tải OSM thất bại (\(st), \(ms) ms): \(res.error)")
            }
            self.lock.unlock()
            self.endBG()
        }
    }

    /// Du lieu dang co, doi sang dang cua giao thuc 3 (nguon du phong khi khong tai duoc o vector). nil = chua co gi.
    func shapes() -> (list: [TileShape], center: CLLocationCoordinate2D, radius: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let c = center, !(ways.isEmpty && waters.isEmpty) else { return nil }
        var out: [TileShape] = []
        out.reserveCapacity(ways.count + waters.count)
        for w in ways {
            let cls: UInt8 = w.weight >= 2.2 ? 4 : (w.weight >= 1.7 ? 3 : (w.weight >= 1.4 ? 2 : (w.weight >= 1.1 ? 1 : 0)))
            out.append(TileShape(cls: cls, lon: w.pts.map { $0.longitude }, lat: w.pts.map { $0.latitude }))
        }
        for r in waters { out.append(TileShape(cls: 8, lon: r.map { $0.longitude }, lat: r.map { $0.latitude })) }
        return (out, c, radius)
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        ways = []
        waters = []
        center = nil
        lastLoad = .distantPast
        failedAt = .distantPast
        failStreak = 0
    }

    private static let servers = [
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
        "https://overpass.openstreetmap.fr/api/interpreter",
    ]

    private struct FetchResult {
        var roads: [RoadWay]?
        var waters: [[CLLocationCoordinate2D]] = []
        var error = ""
        var server = ""
        var raw: Data?
    }

    /// Goi tat ca may chu Overpass DONG THOI, lay ket qua dau tien thanh cong (truoc day thu lan luot, moi cai toi 9 s).
    /// Ket qua RONG khong duoc nhan ngay: cho may chu khac tra loi, chi khi khong ai co du lieu moi dung ket qua rong.
    private static func fetch(around c: CLLocationCoordinate2D, radius: Double) async -> FetchResult {
        let classes = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"
        // Truy van theo khung toa do (bbox) nhanh hon va nhe hon "around": may chu it bi qua tai / het thoi gian
        let dLat = radius / 110_540.0
        let dLon = radius / (111_320.0 * max(0.2, cos(c.latitude * .pi / 180)))
        let a = "(\(c.latitude - dLat),\(c.longitude - dLon),\(c.latitude + dLat),\(c.longitude + dLon))"
        let q = "[out:json][timeout:10];(way[\"highway\"~\"^(\(classes))$\"]\(a);way[\"natural\"=\"water\"]\(a);way[\"landuse\"=\"reservoir\"]\(a);relation[\"natural\"=\"water\"]\(a););out geom qt 4000;"
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: allowed) ?? q)).data(using: .utf8)
        var res = FetchResult()
        res.error = "khong co mang"
        await withTaskGroup(of: (String, Data?, String).self) { group in
            for server in servers {
                group.addTask {
                    let host = URL(string: server)?.host ?? server
                    guard let url = URL(string: server) else { return (host, nil, "URL sai") }
                    var req = URLRequest(url: url, timeoutInterval: 12)
                    req.httpMethod = "POST"
                    req.setValue("TTSDash/0.7 (xe dien, man hinh phu)", forHTTPHeaderField: "User-Agent")
                    req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    req.httpBody = body
                    do {
                        let (data, resp) = try await URLSession.shared.data(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        guard code == 200 else { return (host, nil, "HTTP \(code)") }
                        return (host, data, "")
                    } catch {
                        return (host, nil, error.localizedDescription)
                    }
                }
            }
            var emptyHost = ""
            var emptyRaw: Data?
            for await (host, data, err) in group {
                if let data = data, let parsed = parse(data) {
                    if parsed.roads.isEmpty && parsed.waters.isEmpty {
                        // Rong: co the may chu loi, cung co the khu vuc that su khong co duong. Doi may chu khac.
                        emptyHost = host
                        emptyRaw = data
                        continue
                    }
                    res.roads = parsed.roads
                    res.waters = parsed.waters
                    res.error = ""
                    res.server = host
                    res.raw = data
                    group.cancelAll()
                    return
                }
                if let data = data {   // may chu tra ve cai gi do khong dung (trang loi, ket qua cat cut do het thoi gian...): ghi lai de chan doan
                    let snip = (String(data: data.prefix(120), encoding: .utf8) ?? "").replacingOccurrences(of: "\n", with: " ")
                    res.error = "\(host): du lieu khong dung (\(snip))"
                } else {
                    res.error = "\(host): \(err.isEmpty ? "loi khong ro" : err)"
                }
                AppLog.shared.add("LOI", "Overpass \(res.error)")
            }
            if res.roads == nil, let raw = emptyRaw, let parsed = parse(raw) {
                res.roads = parsed.roads
                res.waters = parsed.waters
                res.error = ""
                res.server = emptyHost
                res.raw = raw
            }
        }
        return res
    }

    /// Doc JSON Overpass thanh duong + vung nuoc.
    fileprivate static func parse(_ data: Data) -> (roads: [RoadWay], waters: [[CLLocationCoordinate2D]])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let els = root["elements"] as? [[String: Any]] else { return nil }
        // Overpass het thoi gian / het bo nho van tra HTTP 200 kem ket qua CAT CUT trong "remark": bo, dung de ve se ra duong thieu / linh tinh
        if let remark = (root["remark"] as? String)?.lowercased(),
           remark.contains("error") || remark.contains("timed out") || remark.contains("out of memory") { return nil }
        var roads: [RoadWay] = []
        var waters: [[CLLocationCoordinate2D]] = []
        for e in els {
            let type = e["type"] as? String ?? ""
            let tags = e["tags"] as? [String: String] ?? [:]
            if type == "way", let g = e["geometry"] as? [[String: Double]] {
                let pts = coords(g)
                if let hw = tags["highway"] {
                    if pts.count >= 2, let wgt = roadWeight(hw, tags) { roads.append(RoadWay(pts: pts, weight: wgt)) }
                } else if pts.count >= 4, let f = pts.first, let l = pts.last,
                          abs(f.latitude - l.latitude) < 1e-9, abs(f.longitude - l.longitude) < 1e-9 {
                    waters.append(pts)   // chi nhan vung nuoc KHEP KIN
                }
            } else if type == "relation", let members = e["members"] as? [[String: Any]] {
                var pieces: [[CLLocationCoordinate2D]] = []
                for m in members where (m["role"] as? String) == "outer" {
                    if let g = m["geometry"] as? [[String: Double]] {
                        let pts = coords(g)
                        if pts.count >= 2 { pieces.append(pts) }
                    }
                }
                waters.append(contentsOf: stitch(pieces))
            }
        }
        return (roads, waters)
    }

    // MARK: Bo nho dem tren dia: mo app lai o cho cu thi co duong ngay, khong doi mang

    private static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
    fileprivate static func saveCache(_ raw: Data, center c: CLLocationCoordinate2D) {
        try? raw.write(to: cacheDir.appendingPathComponent("osm-cache.json"))
        let meta = "\(c.latitude),\(c.longitude),\(Date().timeIntervalSince1970)"
        try? meta.write(to: cacheDir.appendingPathComponent("osm-cache.meta"), atomically: true, encoding: .utf8)
    }
    fileprivate static func loadCache(near c: CLLocationCoordinate2D) -> (roads: [RoadWay], waters: [[CLLocationCoordinate2D]], center: CLLocationCoordinate2D)? {
        guard let meta = try? String(contentsOf: cacheDir.appendingPathComponent("osm-cache.meta"), encoding: .utf8) else { return nil }
        let p = meta.split(separator: ",").compactMap { Double($0) }
        guard p.count == 3 else { return nil }
        let center = CLLocationCoordinate2D(latitude: p[0], longitude: p[1])
        guard Geo.distance(center, c) < 250, Date().timeIntervalSince1970 - p[2] < 7 * 86400,
              let raw = try? Data(contentsOf: cacheDir.appendingPathComponent("osm-cache.json")),
              let parsed = parse(raw) else { return nil }
        return (parsed.roads, parsed.waters, center)
    }

    /// Trong so uu tien cua duong; nil = bo (khong phai duong that tren mat dat hoac khong cho xe cong cong di).
    private static func roadWeight(_ hw: String, _ tags: [String: String]) -> Double? {
        if let t = tags["tunnel"], t != "no" { return nil }                       // ham: khong thay tren mat dat
        if let a = tags["access"], a == "private" || a == "no" { return nil }     // duong rieng
        if tags["area"] == "yes" { return nil }                                  // vien khu vuc, khong phai duong
        if let l = tags["layer"], let n = Int(l), n < 0 { return nil }
        if hw == "service", let sv = tags["service"],
           ["parking_aisle", "driveway", "drive-through", "emergency_access"].contains(sv) { return nil }
        switch hw {
        case "motorway", "trunk", "motorway_link", "trunk_link": return 2.2
        case "primary", "primary_link": return 2.0
        case "secondary", "secondary_link": return 1.7
        case "tertiary", "tertiary_link": return 1.4
        case "residential", "unclassified", "living_street": return 1.1
        case "service": return 0.8
        default: return 0.8
        }
    }

    private static func coords(_ g: [[String: Double]]) -> [CLLocationCoordinate2D] {
        g.compactMap { p -> CLLocationCoordinate2D? in
            guard let la = p["lat"], let lo = p["lon"] else { return nil }
            return CLLocationCoordinate2D(latitude: la, longitude: lo)
        }
    }

    /// Noi cac doan bo ho (outer) roi nhau thanh vong kin; chi giu vong da khep kin.
    private static func stitch(_ input: [[CLLocationCoordinate2D]]) -> [[CLLocationCoordinate2D]] {
        func same(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Bool {
            abs(a.latitude - b.latitude) < 1e-9 && abs(a.longitude - b.longitude) < 1e-9
        }
        var pool = input
        var rings: [[CLLocationCoordinate2D]] = []
        while var cur = pool.popLast() {
            var guardN = 0
            while !same(cur.first!, cur.last!) && guardN < 64 {
                guardN += 1
                var joined = false
                for (i, p) in pool.enumerated() {
                    if same(cur.last!, p.first!) { cur.append(contentsOf: p.dropFirst()); pool.remove(at: i); joined = true; break }
                    if same(cur.last!, p.last!) { cur.append(contentsOf: p.reversed().dropFirst()); pool.remove(at: i); joined = true; break }
                }
                if !joined { break }
            }
            if cur.count >= 4 && same(cur.first!, cur.last!) { rings.append(cur) }
        }
        return rings
    }

    // MARK: Chon loc (cham, ~1 lan/giay) va chieu (nhe, moi khung)

    /// Cua so HIEN THI cua ban do tren board, theo don vi met trong he toa do xe (+y = phia truoc).
    private static func window(_ range: Double) -> (xmax: Double, ymin: Double, ymax: Double) {
        (range * 2.3, -range * 0.62, range * 1.2)
    }

    /// Cua so CHON LOC: rong hon cua so hien thi de dung tiep duoc khi xe di them vai chuc met hoac re nhe
    /// (cua so hien thi chi du hon 0.05 x tam nhin phia truoc nen neu khong rong hon thi vua di vai met la thung o mep tren).
    private static func selWindow(_ range: Double) -> (xmax: Double, ymin: Double, ymax: Double) {
        (range * 2.5, -range * 0.9, range * 1.8)
    }

    private func toLocal(_ way: [CLLocationCoordinate2D], c: CLLocationCoordinate2D, cs: Double, sn: Double, kx: Double) -> [(Double, Double)] {
        way.map { p in
            let dx = (p.longitude - c.longitude) * kx
            let dy = (p.latitude - c.latitude) * 110_540.0
            return (dx * cs - dy * sn, dx * sn + dy * cs)
        }
    }

    /// Chon duong / ho quan trong nhat quanh (c, heading) trong cua so rong. Ton cong (quet hang nghin duong): goi ~1 lan/giay,
    /// chay o luong nen. Ket qua dung tiep duoc cho cac khung sau bang `project` (chi phi rat nho).
    func select(at c: CLLocationCoordinate2D, heading: Double, range: Double) -> SideSelection {
        lock.lock()
        let ways = self.ways
        let waters = self.waters
        let gen = self.generation
        lock.unlock()
        let th = heading * .pi / 180
        let cs = cos(th), sn = sin(th)
        let kx = cos(c.latitude * .pi / 180) * 111_320.0
        let w = SideRoadStore.selWindow(range)
        let roads = selectRoads(ways, c: c, cs: cs, sn: sn, kx: kx, range: range, w: w)
        let wat = selectWaters(waters, c: c, cs: cs, sn: sn, kx: kx, range: range, w: w)
        return SideSelection(anchor: c, heading: heading, range: range, generation: gen, roads: roads, waters: wat, createdAt: Date())
    }

    private func selectRoads(_ ways: [RoadWay], c: CLLocationCoordinate2D, cs: Double, sn: Double, kx: Double,
                             range: Double, w: (xmax: Double, ymin: Double, ymax: Double)) -> [[(Double, Double)]] {
        guard !ways.isEmpty else { return [] }
        var runs: [([(Double, Double)], Double)] = []
        // Cua so chon loc nam trong vong tron ban kinh ~3.1 x tam nhin quanh xe: duong nao co khung bao nam ngoai hinh vuong
        // 3.3 x tam nhin thi chac chan khong co doan nao vao khung -> bo qua
        let reach = range * 3.3
        let dLat = reach / 110_540.0
        let dLon = reach / max(1.0, kx)
        for rw in ways {
            if rw.maxLat < c.latitude - dLat || rw.minLat > c.latitude + dLat ||
                rw.maxLon < c.longitude - dLon || rw.minLon > c.longitude + dLon { continue }
            let local = toLocal(rw.pts, c: c, cs: cs, sn: sn, kx: kx)
            let weight = rw.weight
            var cur: [(Double, Double)] = []
            func flush() {
                if cur.count >= 2 { runs.append((cur, weight)) }
                cur = []
            }
            for i in 1..<local.count {
                guard let (a, b) = SideRoadStore.clip(local[i - 1], local[i], xmax: w.xmax, ymin: w.ymin, ymax: w.ymax) else {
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
        var items: [(pts: [(Double, Double)], score: Double)] = []
        let cy = range * 0.5
        let minLen = max(12.0, range * 0.12)
        for (r, weight) in runs {
            let idx = RoutePlan.simplify(r, forced: [], tol: 2.5)
            if idx.count < 2 { continue }
            var pts: [(Double, Double)] = []
            pts.reserveCapacity(idx.count)
            for k in idx { pts.append(r[k]) }
            var len = 0.0
            for k in 1..<r.count { len += hypot(r[k].0 - r[k - 1].0, r[k].1 - r[k - 1].1) }
            if len < minLen { continue }
            var dmin = Double.greatestFiniteMagnitude
            for p in r {
                let d = hypot(p.0, p.1 - cy)
                if d < dmin { dmin = d }
            }
            items.append((pts, dmin / weight))   // duong lon duoc uu tien hon ngo nho
        }
        items.sort { $0.score < $1.score }
        var chosen: [[(Double, Double)]] = []
        var total = 0
        for it in items {
            if chosen.count >= 48 { break }
            var p = it.pts
            if p.count > 16 {   // doan dai: lay deu theo chi so, giu dau va cuoi
                let step = Double(p.count - 1) / 15.0
                var q: [(Double, Double)] = []
                for k in 0..<16 { q.append(it.pts[min(it.pts.count - 1, Int((Double(k) * step).rounded()))]) }
                p = q
            }
            if total + p.count > 320 { continue }
            chosen.append(p)
            total += p.count
        }
        return chosen
    }

    private func selectWaters(_ waters: [[CLLocationCoordinate2D]], c: CLLocationCoordinate2D, cs: Double, sn: Double, kx: Double,
                              range: Double, w: (xmax: Double, ymin: Double, ymax: Double)) -> [[(Double, Double)]] {
        guard !waters.isEmpty else { return [] }
        var items: [(pts: [(Double, Double)], area: Double)] = []
        for ring in waters {
            var local = toLocal(ring, c: c, cs: cs, sn: sn, kx: kx)
            if let f = local.first, let l = local.last, abs(f.0 - l.0) < 0.01, abs(f.1 - l.1) < 0.01 { local.removeLast() }
            if local.count < 3 { continue }
            let clipped = SideRoadStore.clipPolygon(local, xmax: w.xmax, ymin: w.ymin, ymax: w.ymax)
            if clipped.count < 3 { continue }
            let idx = RoutePlan.simplify(clipped, forced: [], tol: max(2.5, range * 0.02))
            if idx.count < 3 { continue }
            var pts: [(Double, Double)] = []
            for k in idx { pts.append(clipped[k]) }
            var a = 0.0
            for i in 0..<pts.count {
                let p = pts[i], q = pts[(i + 1) % pts.count]
                a += p.0 * q.1 - q.0 * p.1
            }
            let area = abs(a) / 2
            if area < max(80.0, range * range * 0.004) { continue }
            items.append((pts, area))
        }
        items.sort { $0.area > $1.area }
        var chosen: [[(Double, Double)]] = []
        var total = 0
        for it in items {
            if chosen.count >= 8 { break }
            if total + it.pts.count > 160 { continue }
            chosen.append(it.pts)
            total += it.pts.count
        }
        return chosen
    }

    /// Goi trong cho board xoa du lieu cu (chua co du lieu duong nhanh nao).
    func emptyPackets(maxWrite: Int) -> [Data] {
        let limit = max(60, min(maxWrite, 240))
        return SideRoadStore.chunk(code: 0x04, polys: [], limit: limit) + SideRoadStore.chunk(code: 0x03, polys: [], limit: limit)
    }

    /// Chieu ket qua chon loc sang vi tri / huong / tam nhin HIEN TAI, cat theo khung hien thi roi chia thanh cac goi
    /// 0x04 (ho) va 0x03 (duong): [code, co (bit0 = dau, bit1 = cuoi), so doan, (so diem, (x,y int16) x N)...].
    /// Chi vai tram diem nen goi duoc moi khung ma khong ton CPU.
    func project(_ s: SideSelection, at c: CLLocationCoordinate2D, heading: Double, range: Double, maxWrite: Int) -> [Data] {
        let d = FrameDelta(anchor: s.anchor, anchorHeading: s.heading, current: c, currentHeading: heading)
        let w = SideRoadStore.window(range)
        let limit = max(60, min(maxWrite, 240))
        let minLen = max(12.0, range * 0.12)

        var roadsOut: [[(Int, Int)]] = []
        var total = 0
        for line in s.roads {
            if roadsOut.count >= 32 { break }
            if line.count < 2 { continue }
            var pts: [(Double, Double)] = []
            pts.reserveCapacity(line.count)
            for p in line { pts.append(d.apply(p)) }
            var runs: [[(Double, Double)]] = []
            var cur: [(Double, Double)] = []
            for i in 1..<pts.count {
                if let (a, b) = SideRoadStore.clip(pts[i - 1], pts[i], xmax: w.xmax, ymin: w.ymin, ymax: w.ymax) {
                    if let last = cur.last, abs(last.0 - a.0) < 0.01, abs(last.1 - a.1) < 0.01 {
                        cur.append(b)
                    } else {
                        if cur.count >= 2 { runs.append(cur) }
                        cur = [a, b]
                    }
                } else {
                    if cur.count >= 2 { runs.append(cur) }
                    cur = []
                }
            }
            if cur.count >= 2 { runs.append(cur) }
            for r in runs {
                if roadsOut.count >= 32 { break }
                var len = 0.0
                for k in 1..<r.count { len += hypot(r[k].0 - r[k - 1].0, r[k].1 - r[k - 1].1) }
                if len < minLen { continue }
                var p = SideRoadStore.toInts(r)
                if p.count < 2 { continue }
                if p.count > 16 {
                    let step = Double(p.count - 1) / 15.0
                    var q: [(Int, Int)] = []
                    for k in 0..<16 { q.append(p[min(p.count - 1, Int((Double(k) * step).rounded()))]) }
                    p = q
                }
                if total + p.count > 200 { continue }
                roadsOut.append(p)
                total += p.count
            }
        }

        var watersOut: [[(Int, Int)]] = []
        var wtotal = 0
        for ring in s.waters {
            if watersOut.count >= 8 { break }
            if ring.count < 3 { continue }
            var pts: [(Double, Double)] = []
            pts.reserveCapacity(ring.count)
            for p in ring { pts.append(d.apply(p)) }
            let clipped = SideRoadStore.clipPolygon(pts, xmax: w.xmax, ymin: w.ymin, ymax: w.ymax)
            if clipped.count < 3 { continue }
            let p = SideRoadStore.toInts(clipped)
            if p.count < 3 { continue }
            if wtotal + p.count > 160 { continue }
            watersOut.append(p)
            wtotal += p.count
        }

        var out: [Data] = []
        out += SideRoadStore.chunk(code: 0x04, polys: watersOut, limit: limit)
        out += SideRoadStore.chunk(code: 0x03, polys: roadsOut, limit: limit)
        return out
    }

    /// GIAO THUC 2: dong goi tap da chon (he truc xe luc neo, KHONG cat theo khung hien thi) thanh cac goi 0x04 (ho) + 0x03 (duong),
    /// toa do DECIMET (0.1 m), byte co them bit2 = v2 va bit3..7 = ma tap (0..31). Board giu tap nay va tu dich chuyen / xoay theo
    /// phep bien doi trong goi ban do (xem phone_link.cpp "Giao thuc 2"), nen chi can gui lai moi vai giay thay vi moi khung.
    func v2Packets(_ s: SideSelection, id: Int, maxWrite: Int) -> [Data] {
        let limit = max(60, min(maxWrite, 240))
        let flagBits = UInt8(4 | ((id & 31) << 3))
        var roadsOut: [[(Int, Int)]] = []
        var total = 0
        for line in s.roads {
            if roadsOut.count >= 48 { break }
            let p = SideRoadStore.toDecimeters(line)
            if p.count < 2 || p.count > 16 { continue }
            if total + p.count > 320 { continue }
            roadsOut.append(p)
            total += p.count
        }
        var watersOut: [[(Int, Int)]] = []
        var wtotal = 0
        for ring in s.waters {
            if watersOut.count >= 8 { break }
            let p = SideRoadStore.toDecimeters(ring)
            if p.count < 3 { continue }
            if wtotal + p.count > 160 { continue }
            watersOut.append(p)
            wtotal += p.count
        }
        return SideRoadStore.chunk(code: 0x04, polys: watersOut, limit: limit, flagBits: flagBits)
            + SideRoadStore.chunk(code: 0x03, polys: roadsOut, limit: limit, flagBits: flagBits)
    }

    /// So nguyen 16 bit co dau, little-endian (cat ve gioi han int16).
    static func le16Bytes(_ v: Int) -> [UInt8] {
        let u = UInt16(bitPattern: Int16(clamping: v))
        return [UInt8(u & 0xFF), UInt8(u >> 8)]
    }

    /// Met -> decimet (so nguyen), bo diem lien tiep trung nhau.
    private static func toDecimeters(_ pts: [(Double, Double)]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        out.reserveCapacity(pts.count)
        for p in pts {
            let q = (safeInt((p.0 * 10).rounded()), safeInt((p.1 * 10).rounded()))
            if let l = out.last, l.0 == q.0, l.1 == q.1 { continue }
            out.append(q)
        }
        return out
    }

    /// Lam tron sang so nguyen (met), bo diem lien tiep trung nhau.
    private static func toInts(_ pts: [(Double, Double)]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        out.reserveCapacity(pts.count)
        for p in pts {
            let q = (safeInt(p.0.rounded()), safeInt(p.1.rounded()))
            if let l = out.last, l.0 == q.0, l.1 == q.1 { continue }
            out.append(q)
        }
        return out
    }

    /// Chia danh sach doan thanh cac goi <= limit byte. Luon tra ve it nhat 1 goi (rong) de board xoa du lieu cu.
    private static func chunk(code: UInt8, polys: [[(Int, Int)]], limit: Int, flagBits: UInt8 = 0) -> [Data] {
        var chunks: [[[(Int, Int)]]] = []
        var cur: [[(Int, Int)]] = []
        var size = 3
        for p in polys {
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
            let first: UInt8 = i == 0 ? 1 : 0
            let last: UInt8 = i == chunks.count - 1 ? 2 : 0
            var d = Data([code, first | last | flagBits, UInt8(ch.count)])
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

    /// Cat da giac theo hinh chu nhat (Sutherland-Hodgman).
    static func clipPolygon(_ poly: [(Double, Double)], xmax: Double, ymin: Double, ymax: Double) -> [(Double, Double)] {
        func clipEdge(_ pts: [(Double, Double)], inside: ((Double, Double)) -> Bool,
                      intersect: ((Double, Double), (Double, Double)) -> (Double, Double)) -> [(Double, Double)] {
            var out: [(Double, Double)] = []
            guard var prev = pts.last else { return out }
            for cur in pts {
                if inside(cur) {
                    if !inside(prev) { out.append(intersect(prev, cur)) }
                    out.append(cur)
                } else if inside(prev) {
                    out.append(intersect(prev, cur))
                }
                prev = cur
            }
            return out
        }
        func atX(_ x: Double) -> ((Double, Double), (Double, Double)) -> (Double, Double) {
            { a, b in let t = (x - a.0) / (b.0 - a.0); return (x, a.1 + t * (b.1 - a.1)) }
        }
        func atY(_ y: Double) -> ((Double, Double), (Double, Double)) -> (Double, Double) {
            { a, b in let t = (y - a.1) / (b.1 - a.1); return (a.0 + t * (b.0 - a.0), y) }
        }
        var p = poly
        p = clipEdge(p, inside: { $0.0 >= -xmax }, intersect: atX(-xmax))
        if p.isEmpty { return [] }
        p = clipEdge(p, inside: { $0.0 <= xmax }, intersect: atX(xmax))
        if p.isEmpty { return [] }
        p = clipEdge(p, inside: { $0.1 >= ymin }, intersect: atY(ymin))
        if p.isEmpty { return [] }
        p = clipEdge(p, inside: { $0.1 <= ymax }, intersect: atY(ymax))
        return p
    }

    /// Cat doan thang a-b theo hinh chu nhat (Liang-Barsky). Khong cap phat bo nho (goi hang nghin lan moi lan chon loc).
    private static func clip(_ a: (Double, Double), _ b: (Double, Double), xmax: Double, ymin: Double, ymax: Double)
        -> ((Double, Double), (Double, Double))? {
        var t0 = 0.0, t1 = 1.0
        let dx = b.0 - a.0, dy = b.1 - a.1
        let ps: (Double, Double, Double, Double) = (-dx, dx, -dy, dy)
        let qs: (Double, Double, Double, Double) = (a.0 + xmax, xmax - a.0, a.1 - ymin, ymax - a.1)
        for i in 0..<4 {
            let p: Double
            let q: Double
            switch i {
            case 0: p = ps.0; q = qs.0
            case 1: p = ps.1; q = qs.1
            case 2: p = ps.2; q = qs.2
            default: p = ps.3; q = qs.3
            }
            if p == 0 {
                if q < 0 { return nil }
            } else {
                let t = q / p
                if p < 0 {
                    if t > t1 { return nil }
                    if t > t0 { t0 = t }
                } else {
                    if t < t0 { return nil }
                    if t < t1 { t1 = t }
                }
            }
        }
        return ((a.0 + t0 * dx, a.1 + t0 * dy), (a.0 + t1 * dx, a.1 + t1 * dy))
    }
}

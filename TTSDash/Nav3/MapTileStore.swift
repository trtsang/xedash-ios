import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Kho ban do nen cho board (giao thuc 3): tai o vector z14 cua OpenFreeMap (du lieu OpenStreetMap), giu tren dia, cat thanh o 512 m theo he toa do
/// cua phien. Mot o vector (~2,4 km) tai mot lan la dung mai, nen mat mang giua duong van con ban do; truoc day cu 300 m lai hoi may chu Overpass.
///
/// Cac ham cong khai goi tu luong chinh. Moi viec nang (tai, giai ma, cat o) chay tren hang doi `q`.
final class MapTileStore {
    /// Nguon du lieu qua mang, tach rieng de kiem tra duoc khong can mang. completion goi o luong bat ky.
    typealias Fetch = (_ url: String, _ completion: @escaping (_ status: Int, _ body: Data?) -> Void) -> Void

    /// Chi dung khi kiem tra tren may tinh: thay nguon mang.
    static var testFetch: Fetch?

    static let tileJSON = "https://tiles.openfreemap.org/planet"
    /// Dong ghi cong bat buoc cua OpenFreeMap.
    static let attribution = "OpenFreeMap © OpenMapTiles, Data from OpenStreetMap"
    private static let maxParallel = 3
    private static let maxPrefetch = 120                    // o vector doc tuyen tai truoc cho moi chuyen (o noi thanh ~0,2-0,4 MB qua mang)
    private static let maxPrefetchBytes = 60_000_000        // tinh theo kich thuoc da giai nen
    private static let diskLimit = 60_000_000               // ~1000 o
    private static let maxAge = 30.0 * 86_400               // o cu hon: van dung, nhung tai lai khi co mang
    private static let keepDecoded = 6

    // MARK: Trang thai cho luong chinh

    /// O vua dung xong (goi o luong chinh).
    var onReady: () -> Void = {}
    var onLog: (String) -> Void = { _ in }
    private var cells: [CellID: Nav3Link.CellData] = [:]
    private var mainGen = 0
    /// Dang khong lay duoc ban do tu may chu (de app dung nguon du phong).
    private(set) var failing = false
    private(set) var builtCount = 0

    func cell(_ c: CellID) -> Nav3Link.CellData { cells[c] ?? .pending }

    // MARK: Trang thai rieng cua hang doi q

    private let q = DispatchQueue(label: "ttsdash.tiles", qos: .utility)
    private let fetch: Fetch
    private let dir: URL
    private let clock: () -> Double
    private var gen = 0
    private var frame: EnuFrame?
    private var wanted: [CellID] = []
    private var done: Set<CellID> = []
    private var provisional: Set<CellID> = []               // da dung tam bang nguon du phong
    private var decoded: [TileID: (feats: [TileShape], used: Int)] = [:]
    private var useTick = 0
    private var urgent: [TileID] = []
    private var ahead: [TileID] = []
    private var loading: Set<TileID> = []
    private var onDisk: [TileID: (at: Double, size: Int)] = [:]
    private var diskReady = false
    private var emptyTiles: Set<TileID> = []
    private var refreshed: Set<TileID> = []                 // o cu da thu tai lai trong lan chay nay
    private var template: String?
    private var templateAt = 0.0
    private var templateLoading = false
    private var failStreak = 0
    private var retryAt = 0.0
    private var retryArmed = false
    private var passQueued = false
    private var prefetchBytes = 0
    private var fallback: [TileShape] = []
    private var fallbackCenter: (lat: Double, lon: Double, radius: Double)?
    private var statTiles = 0, statBytes = 0, statFails = 0, statCells = 0, statMs = 0.0

    init(directory: URL? = nil, fetch: Fetch? = nil, clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        dir = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ofm14", isDirectory: true)
        self.fetch = fetch ?? MapTileStore.testFetch ?? MapTileStore.network()
        self.clock = clock
    }

    private static func network() -> Fetch {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = maxParallel
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 40
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        c.httpAdditionalHeaders = ["User-Agent": "TTSDash/\(v) (iOS; e-bike display; github.com/trtsang/xedash-ios)"]
        let s = URLSession(configuration: c)
        return { url, done in
            guard let u = URL(string: url) else { done(-1, nil); return }
            s.dataTask(with: u) { d, r, _ in done((r as? HTTPURLResponse)?.statusCode ?? 0, d) }.resume()
        }
    }

    // MARK: Goi tu luong chinh

    /// Chuyen moi: he toa do moi, cac o da cat cua chuyen truoc bo het (o vector tren dia van giu).
    func begin(frame f: EnuFrame) {
        cells = [:]
        builtCount = 0
        mainGen += 1
        let g = mainGen
        q.async {
            self.gen = g
            self.frame = f
            self.wanted = []
            self.done = []
            self.provisional = []
            self.urgent = []
            self.ahead = []
            self.prefetchBytes = 0
        }
    }
    func end() {
        cells = [:]
        mainGen += 1
        let g = mainGen
        q.async {
            self.gen = g
            self.frame = nil
            self.wanted = []
            self.done = []
            self.provisional = []
            self.urgent = []
            self.ahead = []
            self.decoded = [:]
            self.fallback = []
            self.fallbackCenter = nil
        }
    }
    /// Cac o 512 m board can, quan trong nhat truoc.
    func want(_ list: [CellID]) {
        q.async {
            self.wanted = list
            self.schedule()
        }
    }
    /// Tai truoc o vector doc ca tuyen (goi khi vua co tuyen, luc con mang tot).
    func prefetch(lat: [Double], lon: [Double]) {
        q.async {
            self.ahead = MapTileStore.tiles(alongLat: lat, lon: lon, limit: MapTileStore.maxPrefetch)
            self.prefetchBytes = 0
            self.pump()
        }
    }
    /// Du lieu du phong (Overpass) quanh xe: chi dung cho o ma o vector khong tai duoc.
    func setFallback(_ feats: [TileShape], lat: Double, lon: Double, radius: Double) {
        q.async {
            self.fallback = feats
            self.fallbackCenter = (lat, lon, radius)
            self.provisional = []
            self.schedule()
        }
    }
    func statLine(_ done: @escaping (String) -> Void) {
        q.async {
            let s = "bản đồ OpenFreeMap: tải \(self.statTiles) ô (\(self.statBytes / 1024) KB), lỗi \(self.statFails), trên máy \(self.onDisk.count) ô, dựng \(self.statCells) ô nhỏ (\(Int(self.statMs)) ms), chờ \(self.urgent.count)+\(self.ahead.count)"
            DispatchQueue.main.async { done(s) }
        }
    }

    // MARK: Cat o

    /// O vector doc tuyen, theo thu tu di; ca o ben canh neu tuyen di sat mep (duong nhanh ben kia mep cung can).
    static func tiles(alongLat lat: [Double], lon: [Double], limit: Int, margin: Double = 350) -> [TileID] {
        var out: [TileID] = [], seen = Set<TileID>()
        guard let la0 = lat.first else { return out }
        let dy = margin / 111_000, dx = margin / (111_000 * max(0.2, cos(la0 * .pi / 180)))
        func add(_ la: Double, _ lo: Double) {
            for (a, b) in [(0.0, 0.0), (dy, 0), (-dy, 0), (0, dx), (0, -dx)] {
                let t = TileID.containing(lat: la + a, lon: lo + b)
                if seen.insert(t).inserted { out.append(t) }
            }
        }
        for i in lat.indices {
            if i > 0 {                                      // doan dai: chen diem giua de khong nhay qua o nao
                let n = Int(max(abs(lat[i] - lat[i - 1]), abs(lon[i] - lon[i - 1])) / 0.004)
                if n > 0 { for k in 1...min(n, 500) { let t = Double(k) / Double(n + 1); add(lat[i - 1] + (lat[i] - lat[i - 1]) * t, lon[i - 1] + (lon[i] - lon[i - 1]) * t) } }
            }
            add(lat[i], lon[i])
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }
    /// O vector phu len mot o 512 m (1, 2 hoac 4 o).
    static func tiles(of c: CellID, _ f: EnuFrame) -> [TileID] {
        let x0 = Double(c.x) * CellID.size, y0 = Double(c.y) * CellID.size, m = 2.0
        let a = TileID.containing(lat: f.lat(y0 + CellID.size + m), lon: f.lon(x0 - m)), b = TileID.containing(lat: f.lat(y0 - m), lon: f.lon(x0 + CellID.size + m))
        var out: [TileID] = []
        for y in min(a.y, b.y)...max(a.y, b.y) { for x in min(a.x, b.x)...max(a.x, b.x) { out.append(TileID(x: x, y: y)) } }
        return out
    }

    private func schedule() {
        if passQueued { return }
        passQueued = true
        q.async { self.passQueued = false; self.pass() }
    }

    /// Mot luot: dung toi da vai o roi nhuong hang doi (de cap nhat danh sach can co kip thoi khi xe chay nhanh).
    private func pass() {
        guard let f = frame else { return }
        loadIndex()
        let t0 = clock()
        var out: [(CellID, [UInt8]?, Int)] = []
        var need: [TileID] = []
        var more = false
        for c in wanted where !done.contains(c) {
            var parts: [[TileShape]] = [], missing = false
            for t in MapTileStore.tiles(of: c, f) {
                if let a = features(t) { if !a.isEmpty { parts.append(a) } } else {
                    missing = true
                    if !need.contains(t) { need.append(t) }
                }
            }
            if missing {
                if failStreak >= 2, !provisional.contains(c), let fb = fallbackCenter {
                    let m = c.center, d = Poly.dist(m, Vec2(f.x(fb.lon), f.y(fb.lat)))
                    if d < fb.radius {
                        provisional.insert(c)
                        out.append((c, CellBuilder.build(c, features: fallback, frame: f), 1))
                    }
                }
            } else {
                done.insert(c)
                out.append((c, CellBuilder.build(c, features: parts.count == 1 ? parts[0] : parts.flatMap { $0 }, frame: f), 2))
            }
            if out.count >= 8 || clock() - t0 > 0.06 { more = true; break }
        }
        urgent = more ? need + urgent.filter { !need.contains($0) } : need
        statCells += out.count
        statMs += (clock() - t0) * 1000
        if !out.isEmpty {
            let g = gen
            DispatchQueue.main.async {
                guard g == self.mainGen else { return }
                for (c, b, v) in out { self.cells[c] = b.map { .ready($0, version: v) } ?? .empty }
                self.builtCount += out.count
                self.onReady()
            }
        }
        pump()
        if more { schedule() }
    }

    /// Net ban do cua mot o vector: tu bo nho, hoac doc tu dia. nil = chua co.
    private func features(_ t: TileID) -> [TileShape]? {
        useTick += 1
        if let d = decoded[t] {
            decoded[t]?.used = useTick
            return d.feats
        }
        if emptyTiles.contains(t) { return [] }
        guard onDisk[t] != nil else { return nil }
        guard let d = try? Data(contentsOf: file(t)) else {
            onDisk[t] = nil
            return nil
        }
        let feats = MVT.decode(d, tile: t)
        decoded[t] = (feats, useTick)
        if decoded.count > MapTileStore.keepDecoded, let old = decoded.min(by: { $0.value.used < $1.value.used })?.key { decoded[old] = nil }
        return feats
    }

    // MARK: Dia

    private func file(_ t: TileID) -> URL { dir.appendingPathComponent("\(t.x)_\(t.y).pbf") }

    private func loadIndex() {
        if diskReady { return }
        diskReady = true
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var total = 0
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [] {
            let n = u.deletingPathExtension().lastPathComponent.split(separator: "_").compactMap { Int($0) }
            guard u.pathExtension == "pbf", n.count == 2, let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            let size = v.fileSize ?? 0
            onDisk[TileID(x: n[0], y: n[1])] = (v.contentModificationDate?.timeIntervalSince1970 ?? 0, size)
            total += size
        }
        if total > MapTileStore.diskLimit {                 // qua day: bo cac o cu nhat
            for (t, m) in onDisk.sorted(by: { $0.value.at < $1.value.at }) {
                try? fm.removeItem(at: file(t))
                onDisk[t] = nil
                total -= m.size
                if total < MapTileStore.diskLimit * 3 / 4 { break }
            }
        }
        let ud = UserDefaults.standard
        template = ud.string(forKey: "ofm.template")
        templateAt = ud.double(forKey: "ofm.at")
    }

    // MARK: Mang

    private func pump() {
        loadIndex()
        guard frame != nil || !ahead.isEmpty else { return }
        let now = clock()
        while loading.count < MapTileStore.maxParallel {
            guard let t = nextTile(now) else { return }
            if now < retryAt { armRetry(retryAt - now); return }
            guard let tpl = template, templateAt > 0 else { loadTemplate(); return }
            if now - templateAt >= 86_400 { loadTemplate() }                        // hoi mau moi, trong luc cho van dung mau cu
            start(t, tpl)
        }
    }

    private func nextTile(_ now: Double) -> TileID? {
        for t in urgent where onDisk[t] == nil && !loading.contains(t) && !emptyTiles.contains(t) { return t }
        guard prefetchBytes < MapTileStore.maxPrefetchBytes else { return nil }
        while let t = ahead.first {
            if loading.contains(t) || emptyTiles.contains(t) { ahead.removeFirst(); continue }
            if let d = onDisk[t], now - d.at < MapTileStore.maxAge || refreshed.contains(t) { ahead.removeFirst(); continue }
            return t
        }
        return nil
    }

    private func start(_ t: TileID, _ tpl: String) {
        loading.insert(t)
        refreshed.insert(t)
        if ahead.first == t { ahead.removeFirst() }
        let url = tpl.replacingOccurrences(of: "{z}", with: "\(TileID.zoom)").replacingOccurrences(of: "{x}", with: "\(t.x)").replacingOccurrences(of: "{y}", with: "\(t.y)")
        fetch(url) { code, body in
            let d = body.flatMap(MapTileStore.gunzip)
            self.q.async { self.arrived(t, code, d) }
        }
    }

    private func arrived(_ t: TileID, _ code: Int, _ body: Data?) {
        loading.remove(t)
        let now = clock()
        if code == 200, let d = body, !d.isEmpty {
            success()
            statTiles += 1
            statBytes += d.count
            prefetchBytes += d.count
            let slim = MVT.strip(d)
            do {
                try slim.write(to: file(t), options: .atomic)
                onDisk[t] = (now, slim.count)
            } catch {                                       // het cho tren may: giu tam trong bo nho
                decoded[t] = (MVT.decode(slim, tile: t), useTick)
            }
            if onDisk[t] != nil { decoded[t] = nil }
        } else if code == 200 || code == 204 || code == 404 {
            // O rong: giua bien, hoac mau dia chi da cu (OpenFreeMap doi phien ban hang tuan). Mau cu thi hoi lai mau moi roi thu lai mot lan.
            success()
            if now - templateAt > 3600, onDisk[t] == nil {
                templateAt = 0
                refreshed.remove(t)
                if !urgent.contains(t), !ahead.contains(t) { ahead.insert(t, at: 0) }
            } else if onDisk[t] == nil {
                emptyTiles.insert(t)
            }
        } else {
            statFails += 1
            failure(code)
            if !urgent.contains(t), !ahead.contains(t) { ahead.insert(t, at: 0) }       // o tai truoc bi loi: de danh thu lai
        }
        if frame != nil { schedule() } else { pump() }
    }

    private func success() {
        failStreak = 0
        retryAt = 0
        setFailing(false)
    }
    private func failure(_ code: Int) {
        failStreak += 1
        let wait = min(30, 1.5 * Double(1 << min(5, failStreak - 1)))
        retryAt = clock() + wait
        if failStreak == 1 || failStreak % 10 == 0 { log("tải bản đồ lỗi (mã \(code)), thử lại sau \(Int(wait.rounded(.up))) giây") }
        if failStreak >= 2 { setFailing(true) }
    }
    private func setFailing(_ on: Bool) {
        DispatchQueue.main.async { if self.failing != on { self.failing = on } }
    }
    private func armRetry(_ s: Double) {
        if retryArmed { return }
        retryArmed = true
        q.asyncAfter(deadline: .now() + max(0.05, s)) { self.retryArmed = false; self.pump() }
    }
    private func log(_ s: String) { DispatchQueue.main.async { self.onLog(s) } }

    private func loadTemplate() {
        if templateLoading { return }
        templateLoading = true
        fetch(MapTileStore.tileJSON) { code, body in
            self.q.async {
                self.templateLoading = false
                if code == 200, let d = body.flatMap(MapTileStore.gunzip), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let u = (o["tiles"] as? [String])?.first, u.hasPrefix("https://"), u.contains("{z}"), u.contains("{x}"), u.contains("{y}") {
                    if u != self.template { self.log("bản đồ OpenFreeMap: \(u)") }
                    self.template = u
                    self.templateAt = self.clock()
                    UserDefaults.standard.set(u, forKey: "ofm.template")
                    UserDefaults.standard.set(self.templateAt, forKey: "ofm.at")
                    self.success()
                } else {
                    self.statFails += 1
                    self.failure(code)
                    if self.template != nil { self.templateAt = self.clock() - 86_400 + 600 }      // giu mau cu, 10 phut nua hoi lai
                }
                self.pump()
            }
        }
    }

    /// May chu nen gzip va URLSession tu giai nen; phong khi thieu dau de Content-Encoding thi tu giai o day.
    static func gunzip(_ d: Data) -> Data? {
        guard d.count > 18, d[d.startIndex] == 0x1F, d[d.startIndex + 1] == 0x8B else { return d }
        #if canImport(Darwin)
        let b = [UInt8](d)
        var p = 10
        let fl = b[3]
        if fl & 4 != 0 { p += 2 + Int(b[10]) + Int(b[11]) << 8 }
        if fl & 8 != 0 { while p < b.count, b[p] != 0 { p += 1 }; p += 1 }
        if fl & 16 != 0 { while p < b.count, b[p] != 0 { p += 1 }; p += 1 }
        if fl & 2 != 0 { p += 2 }
        guard p < b.count - 8 else { return nil }
        guard let out = try? (Data(b[p..<(b.count - 8)]) as NSData).decompressed(using: .zlib) else { return nil }
        return out as Data
        #else
        return nil
        #endif
    }
}

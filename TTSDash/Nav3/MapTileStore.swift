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

    /// Noi lay o ban do. `index`: TileJSON (khoa "tiles") hoac style JSON (sources.*.tiles). Dia chi cua VIETMAP co the kem khoa -> khong ghi nhat ky, khong luu xuong may.
    struct Source {
        var id: String                      // doi id = doi nguon
        var name: String
        var folder: String
        var zoom: Int
        var schema: MVT.Schema
        var index: String
        var header: String? = nil           // Authorization (khi di qua may chu rieng)
        var suffix = ""                     // noi vao dia chi o neu mau chua co khoa
        var days = 30.0
        var isPrivate = false
        static let openFreeMap = Source(id: "ofm", name: "OpenFreeMap", folder: "ofm14", zoom: 14, schema: .openMapTiles, index: MapTileStore.tileJSON)
    }
    private static let maxParallel = 3
    private static let maxPrefetch = 120                    // muc 15: gap doi; o vector doc tuyen tai truoc cho moi chuyen (o noi thanh ~0,2-0,4 MB qua mang)
    private static let maxPrefetchBytes = 60_000_000        // tinh theo kich thuoc da giai nen
    private static let diskLimit = 60_000_000               // ~1000 o
    private var maxAge: Double { source.days * 86_400 }     // o cu hon: van dung, nhung tai lai khi co mang
    private var keepDecoded: Int { source.zoom > 14 ? 14 : 6 }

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
    private var dir: URL
    private let root: URL
    private var source = Source.openFreeMap
    private var refused: Set<String> = []                   // nguon tu choi khoa: lan chay nay khong dung nua
    private var trip: (lat: [Double], lon: [Double]) = ([], [])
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
        root = directory?.deletingLastPathComponent() ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = directory ?? root.appendingPathComponent("ofm14", isDirectory: true)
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
            // "dia chi\nAuthorization": dau de chi co khi di qua may chu rieng
            let part = url.split(separator: "\n", maxSplits: 1).map(String.init)
            guard let u = URL(string: part[0]) else { done(-1, nil); return }
            var r = URLRequest(url: u)
            if part.count > 1 { r.setValue(part[1], forHTTPHeaderField: "Authorization") }
            s.dataTask(with: r) { d, r, _ in done((r as? HTTPURLResponse)?.statusCode ?? 0, d) }.resume()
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
    /// Chon nguon ban do. Goi truoc begin / prefetch; cung nguon thi khong lam gi.
    func use(_ s: Source) {
        q.async {
            if self.refused.contains(s.id) { self.change(.openFreeMap) } else { self.change(s) }
        }
    }
    private func change(_ s: Source) {
        if s.id == source.id { return }
        source = s
        dir = root.appendingPathComponent(s.folder, isDirectory: true)
        decoded = [:]; onDisk = [:]; diskReady = false
        emptyTiles = []; refreshed = []; loading = []
        template = nil; templateAt = 0; templateLoading = false
        failStreak = 0; retryAt = 0
        done = []; provisional = []; urgent = []; ahead = []
        prefetchBytes = 0
        setFailing(false)
        log("nguồn bản đồ: \(s.name)")
        if frame != nil { schedule() }
    }
    /// Nguon bao khoa sai / het luot: chuyen han sang OpenFreeMap, tai truoc lai ca tuyen.
    private func refuse(_ code: Int) -> Bool {
        guard source.id != Source.openFreeMap.id, [401, 402, 403, 423].contains(code) else { return false }
        log("\(source.name) từ chối (mã \(code)), dùng bản đồ OpenFreeMap")
        refused.insert(source.id)
        change(.openFreeMap)
        if !trip.lat.isEmpty { ahead = MapTileStore.tiles(alongLat: trip.lat, lon: trip.lon, limit: MapTileStore.maxPrefetch) }
        pump()
        return true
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
            self.trip = (lat, lon)
            self.ahead = MapTileStore.tiles(alongLat: lat, lon: lon, limit: MapTileStore.maxPrefetch * (self.source.zoom > 14 ? 2 : 1), zoom: self.source.zoom)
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
            let s = "bản đồ \(self.source.name): tải \(self.statTiles) ô (\(self.statBytes / 1024) KB), lỗi \(self.statFails), trên máy \(self.onDisk.count) ô, dựng \(self.statCells) ô nhỏ (\(Int(self.statMs)) ms), chờ \(self.urgent.count)+\(self.ahead.count)"
            DispatchQueue.main.async { done(s) }
        }
    }

    // MARK: Cat o

    /// O vector doc tuyen, theo thu tu di; ca o ben canh neu tuyen di sat mep (duong nhanh ben kia mep cung can).
    static func tiles(alongLat lat: [Double], lon: [Double], limit: Int, margin: Double = 350, zoom: Int = 14) -> [TileID] {
        var out: [TileID] = [], seen = Set<TileID>()
        guard let la0 = lat.first else { return out }
        let dy = margin / 111_000, dx = margin / (111_000 * max(0.2, cos(la0 * .pi / 180)))
        func add(_ la: Double, _ lo: Double) {
            for (a, b) in [(0.0, 0.0), (dy, 0), (-dy, 0), (0, dx), (0, -dx)] {
                let t = TileID.containing(lat: la + a, lon: lo + b, z: zoom)
                if seen.insert(t).inserted { out.append(t) }
            }
        }
        for i in lat.indices {
            if i > 0 {                                      // doan dai: chen diem giua de khong nhay qua o nao
                let n = Int(max(abs(lat[i] - lat[i - 1]), abs(lon[i] - lon[i - 1])) / (zoom > 14 ? 0.002 : 0.004))
                if n > 0 { for k in 1...min(n, 500) { let t = Double(k) / Double(n + 1); add(lat[i - 1] + (lat[i] - lat[i - 1]) * t, lon[i - 1] + (lon[i] - lon[i - 1]) * t) } }
            }
            add(lat[i], lon[i])
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }
    /// O vector phu len mot o 512 m (1, 2 hoac 4 o).
    static func tiles(of c: CellID, _ f: EnuFrame, zoom: Int = 14) -> [TileID] {
        let x0 = Double(c.x) * CellID.size, y0 = Double(c.y) * CellID.size, m = 2.0
        let a = TileID.containing(lat: f.lat(y0 + CellID.size + m), lon: f.lon(x0 - m), z: zoom), b = TileID.containing(lat: f.lat(y0 - m), lon: f.lon(x0 + CellID.size + m), z: zoom)
        var out: [TileID] = []
        for y in min(a.y, b.y)...max(a.y, b.y) { for x in min(a.x, b.x)...max(a.x, b.x) { out.append(TileID(x: x, y: y, z: zoom)) } }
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
            for t in MapTileStore.tiles(of: c, f, zoom: source.zoom) {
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
        let feats = MVT.decode(d, tile: t, source.schema)
        decoded[t] = (feats, useTick)
        if decoded.count > keepDecoded, let old = decoded.min(by: { $0.value.used < $1.value.used })?.key { decoded[old] = nil }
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
            onDisk[TileID(x: n[0], y: n[1], z: source.zoom)] = (v.contentModificationDate?.timeIntervalSince1970 ?? 0, size)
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
        if source.isPrivate { return }                       // mau dia chi co khoa: moi lan chay hoi lai, khong ghi xuong may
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
            if let d = onDisk[t], now - d.at < maxAge || refreshed.contains(t) { ahead.removeFirst(); continue }
            return t
        }
        return nil
    }

    private func start(_ t: TileID, _ tpl: String) {
        loading.insert(t)
        refreshed.insert(t)
        if ahead.first == t { ahead.removeFirst() }
        let url = MapTileStore.fill(tpl, t)
        let id = source.id
        fetch(signed(url)) { code, body in
            let d = body.flatMap(MapTileStore.gunzip)
            self.q.async { if id == self.source.id { self.arrived(t, code, d) } }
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
            let slim = MVT.strip(d, source.schema)
            do {
                try slim.write(to: file(t), options: .atomic)
                onDisk[t] = (now, slim.count)
            } catch {                                       // het cho tren may: giu tam trong bo nho
                decoded[t] = (MVT.decode(slim, tile: t, source.schema), useTick)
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
        } else if refuse(code) {
            return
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
        let src = source
        fetch(signed(src.index)) { code, body in
            self.q.async {
                guard src.id == self.source.id else { return }
                self.templateLoading = false
                if code == 200, let d = body.flatMap(MapTileStore.gunzip), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let u = MapTileStore.template(in: o).map({ $0 + ($0.contains("apikey=") ? "" : src.suffix) }), u.hasPrefix("https://"), u.contains("{z}"), u.contains("{x}"), u.contains("{y}") {
                    if u != self.template { self.log("bản đồ \(src.name): \(u.split(separator: "?").first.map(String.init) ?? "")") }
                    self.template = u
                    self.templateAt = self.clock()
                    if !src.isPrivate {
                        UserDefaults.standard.set(u, forKey: "ofm.template")
                        UserDefaults.standard.set(self.templateAt, forKey: "ofm.at")
                    }
                    self.success()
                } else if self.refuse(code) {
                    return
                } else {
                    self.statFails += 1
                    self.failure(code)
                    if self.template != nil { self.templateAt = self.clock() - 86_400 + 600 }      // giu mau cu, 10 phut nua hoi lai
                }
                self.pump()
            }
        }
    }

    /// Thu mot nguon: tai mot o o trung tam Ha Noi. Tra ve so net ve duoc, hoac so am cua ma loi HTTP.
    static func probe(_ src: Source) async -> Int {
        let get = testFetch ?? network(), sign = src.header.map { "\n" + $0 } ?? ""
        func ask(_ u: String) async -> (Int, Data?) { await withCheckedContinuation { k in get(u + sign) { k.resume(returning: ($0, $1)) } } }
        let (c, d) = await ask(src.index)
        guard c == 200, let j = d.flatMap(gunzip), let o = (try? JSONSerialization.jsonObject(with: j)) as? [String: Any], let u = template(in: o) else { return -max(1, c) }
        let t = TileID.containing(lat: 21.0285, lon: 105.8522, z: src.zoom)
        let (c2, b) = await ask(fill(u + (u.contains("apikey=") ? "" : src.suffix), t))
        guard c2 == 200, let p = b.flatMap(gunzip) else { return -max(1, c2) }
        let n = MVT.decode(p, tile: t, src.schema).count
        return n > 0 ? n : -200
    }
    private static func fill(_ u: String, _ t: TileID) -> String {
        u.replacingOccurrences(of: "{z}", with: "\(t.z)").replacingOccurrences(of: "{x}", with: "\(t.x)").replacingOccurrences(of: "{y}", with: "\(t.y)")
    }

    private func signed(_ url: String) -> String { source.header.map { url + "\n" + $0 } ?? url }

    /// Mau dia chi o: TileJSON, hoac style JSON (lay nguon vector dau tien co danh sach "tiles").
    static func template(in o: [String: Any]) -> String? {
        if let u = (o["tiles"] as? [String])?.first { return u }
        let all = (o["sources"] as? [String: [String: Any]] ?? [:]).filter { $0.value["type"] as? String == "vector" }
        return ((all["openmaptiles"] ?? all.sorted { $0.key < $1.key }.first?.value)?["tiles"] as? [String])?.first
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

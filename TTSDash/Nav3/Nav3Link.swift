import Foundation

/// Dieu phoi viec dua tuyen + ban do + vi tri xuong board theo giao thuc 3. Bluetooth KEO tung goi (`pull`) moi khi con cho trong hang doi, nen
/// goi vi tri luon di truoc va luon mang so lieu moi nhat, khong bao gio xep hang sau mot dong du lieu cu.
///
/// Thu tu uu tien: mo phien -> vi tri -> tuyen moi -> o ban do gan xe truoc, xa sau.
final class Nav3Link {
    struct Stats {
        var fixes = 0, tilesSent = 0, routesSent = 0, bytes = 0, resends = 0, bad = 0, sessions = 0
    }
    private(set) var stats = Stats()

    /// Noi cap khoi du lieu cua mot o (da dung san). .pending = chua co, hoi lai sau; .empty = khong co gi de ve.
    enum CellData { case pending, empty, ready([UInt8], version: Int) }
    var cellProvider: (CellID) -> CellData = { _ in .pending }
    var onLog: (String) -> Void = { _ in }

    private(set) var frame: EnuFrame?
    private var session: UInt8 = 0
    private enum Phase { case idle, opening(sentAt: Double, tries: Int), ready }
    private var phase = Phase.idle

    // Tuyen
    private var route: Nav3Route?
    private var routeId: UInt8 = 0
    private(set) var ackedRouteId: UInt8 = 0       // tuyen board DANG giu (0 = chua co)
    private var routeSentAt = 0.0
    private var routeTries = 0
    private var routeInFlight = false

    // O ban do
    private struct Slot {
        enum State { case free, sending, sent(Double), ok }
        var cell: CellID?
        var version = 0
        var gen: UInt8 = 0
        var state = State.free
        var tries = 0
    }
    private var slots = [Slot](repeating: Slot(), count: Nav3Wire.slots)
    private var slotOf: [CellID: Int] = [:]
    private var emptyCells: Set<CellID> = []
    private var wanted: [CellID] = []
    private var wantedSet: Set<CellID> = []

    // Khoi dang gui do
    private var parts: [[UInt8]] = []
    private var partAt = 0
    private enum Job { case none, route, tile(Int) }
    private var job = Job.none

    // Vi tri
    private var fix: Nav3Fix?
    private var fixDirty = false
    private var seq: UInt8 = 0
    /// Cong them vao tuoi du lieu (giay), xem Nav3Fix.encode
    var lead = 0.25

    /// Gioi han toc do gui ban do de goi vi tri khong phai doi lau: moi nhip duoc them mot so goi.
    private var tokens = 0
    private let maxTokens = 60

    // MARK: Dieu khien

    /// Bat dau dan duong: phien moi voi goc toa do moi.
    func start(origin: EnuFrame) {
        frame = origin
        session = UInt8.random(in: 1...255)
        phase = .idle
        route = nil
        routeId = 0
        forgetBoard()
        fix = nil
        fixDirty = false
        wanted = []
        wantedSet = []
        emptyCells = []
        stats.sessions += 1
    }
    /// Ket thuc dan duong (goi 0x00 do noi goi tu gui).
    func stop() {
        frame = nil
        phase = .idle
        route = nil
        forgetBoard()
        fix = nil
        fixDirty = false
    }
    var active: Bool { frame != nil }
    var ready: Bool { if case .ready = phase { return true }; return false }
    /// Board da co tuyen hien tai chua
    var routeReady: Bool { route != nil && ackedRouteId == routeId }

    func setRoute(_ r: Nav3Route) {
        route = r
        routeId = routeId == 255 ? 1 : routeId + 1
        routeInFlight = false
        routeTries = 0
        if case .route = job { cancelJob() }
    }
    var currentRouteId: UInt8 { routeId }

    /// Danh sach o can co tren board, quan trong nhat truoc.
    func setWanted(_ list: [CellID]) {
        wanted = Array(list.prefix(Nav3Wire.slots))
        wantedSet = Set(wanted)
    }
    /// Du lieu ban do vua doi: cac o tung bao trong co the da co duong.
    func cellsChanged() { emptyCells = [] }

    func setFix(_ f: Nav3Fix) {
        fix = f
        fixDirty = true
    }
    func grant(_ n: Int) { tokens = min(maxTokens, tokens + n) }

    /// Con viec phai gui ngay (ngoai vi tri) khong: dung de chon nhip hen gio. O chua tai xong tu mang thi khong tinh.
    var hasUploads: Bool {
        if !active { return false }
        if !ready || !parts.isEmpty || (route != nil && !routeReady) { return true }
        return wanted.contains {
            if slotOf[$0] != nil || emptyCells.contains($0) { return false }
            if case .ready = cellProvider($0) { return true }
            return false
        }
    }
    /// So o board da co / so o can (de hien trong app).
    var progress: (have: Int, need: Int) {
        var h = 0
        for c in wanted {
            if emptyCells.contains(c) { h += 1; continue }
            if let i = slotOf[c], case .ok = slots[i].state { h += 1 }
        }
        return (h, wanted.count)
    }

    // MARK: Ket noi

    /// Vua noi (lai) Bluetooth va board bao biet giao thuc 3: mo lai phien, giu nguyen nhung gi da gui neu board bao con giu.
    func linkUp() {
        guard active else { return }
        phase = .idle
        cancelJob()
        for i in slots.indices { if case .sent = slots[i].state { slots[i].state = .sending } }     // chua duoc xac nhan: se gui lai
        routeInFlight = false
        routeTries = 0
        fixDirty = fix != nil
    }
    func linkDown() {
        phase = .idle
        cancelJob()
    }

    private func forgetBoard() {
        ackedRouteId = 0
        routeInFlight = false
        routeTries = 0
        for i in slots.indices { slots[i] = Slot(cell: nil, version: 0, gen: slots[i].gen, state: .free, tries: 0) }
        slotOf = [:]
        cancelJob()
    }
    private func cancelJob() {
        parts = []
        partAt = 0
        job = .none
    }

    /// Board tra loi (ACTION 0x09).
    func onAck(kind: UInt8, id: UInt8, status: UInt8, detail: UInt8, now: Double) {
        guard active else { return }
        switch kind {
        case 4:                                         // tra loi mo phien
            guard id == session, case .opening = phase else { return }
            if status == 1 {
                ackedRouteId = detail
                onLog("board còn giữ tuyến + bản đồ của chuyến này, chỉ gửi phần thiếu")
            } else {
                forgetBoard()
            }
            phase = .ready
        case 3:                                         // board khong biet phien nay (vua khoi dong lai)
            if case .ready = phase {
                forgetBoard()
                phase = .idle
            }
        case 1:
            guard id == routeId else { return }
            if status == 1 {
                ackedRouteId = id
                routeInFlight = false
                routeTries = 0
            } else {
                if status == 2 { stats.bad += 1 }
                routeInFlight = false                   // gui lai (toi da vai lan, xem pull)
            }
        case 2:
            let i = Int(id)
            guard i < slots.count, slots[i].cell != nil, slots[i].gen == detail else { return }
            if status == 1 {
                slots[i].state = .ok
                slots[i].tries = 0
            } else {
                if status == 2 { stats.bad += 1 }
                slots[i].state = .sending
            }
        default: break
        }
    }

    // MARK: Lay goi ke tiep

    /// maxWrite: so byte toi da mot lan ghi. nil = luc nay khong co gi de gui.
    func pull(now: Double, maxWrite: Int) -> [UInt8]? {
        guard let f = frame else { return nil }
        switch phase {
        case .idle:
            phase = .opening(sentAt: now, tries: 1)
            return count(Nav3Wire.session(session, frame: f))
        case .opening(let at, let tries):
            guard now - at > min(3, 0.8 * Double(tries)) else { return nil }
            phase = .opening(sentAt: now, tries: tries + 1)
            return count(Nav3Wire.session(session, frame: f))
        case .ready: break
        }
        if fixDirty, var p = fix {
            fixDirty = false
            if p.routeId != ackedRouteId {              // board chua co tuyen nay: chi dua vi tri, chua bam tuyen
                p.flags &= ~(Nav3Fix.onRoute | Nav3Fix.arrived)
            }
            seq &+= 1
            stats.fixes += 1
            return count(p.encode(session: session, seq: seq, now: now, lead: lead))
        }
        guard tokens > 0 else { return nil }
        // Tuyen moi duoc chen ngang o ban do dang gui do (board tu bo khoi ghep do)
        if routeInFlight, now - routeSentAt > 4 { routeInFlight = false }
        if route != nil, ackedRouteId != routeId, !routeInFlight, routeTries < 6 {
            if case .route = job {} else { startRoute(maxWrite: maxWrite) }
        }
        if let p = nextPart(now: now) { return p }
        for _ in 0..<4 {                                // vai lan: o trong / chua san thi xet o ke tiep
            guard startTile(now: now, maxWrite: maxWrite) else { return nil }
            if let p = nextPart(now: now) { return p }
        }
        return nil
    }

    private func count(_ p: [UInt8]) -> [UInt8] { stats.bytes += p.count; return p }

    private func nextPart(now: Double) -> [UInt8]? {
        guard partAt < parts.count else { return nil }
        let p = parts[partAt]
        partAt += 1
        tokens -= 1
        if partAt == parts.count {
            switch job {
            case .route:
                routeInFlight = true
                routeSentAt = now
                stats.routesSent += 1
            case .tile(let i):
                slots[i].state = .sent(now)
                stats.tilesSent += 1
            case .none: break
            }
            cancelJob()
        }
        return count(p)
    }

    private func startRoute(maxWrite: Int) {
        guard let r = route else { return }
        if case .tile(let i) = job { slots[i].state = .sending }
        cancelJob()
        routeTries += 1
        if routeTries > 1 { stats.resends += 1 }
        guard let p = Nav3Wire.route(session: session, id: routeId, blob: r.blob, maxWrite: maxWrite) else {
            onLog("tuyến quá dài so với gói Bluetooth (\(r.blob.count) B, \(maxWrite) B/gói)")
            routeTries = 99
            return
        }
        parts = p
        job = .route
    }

    /// Chon o ke tiep can gui. false = het viec.
    private func startTile(now: Double, maxWrite: Int) -> Bool {
        for c in wanted {
            if emptyCells.contains(c) { continue }
            if let i = slotOf[c] {
                switch slots[i].state {
                case .sent(let at):
                    if now - at < 4 { continue }        // dang doi board xac nhan
                case .ok:
                    if case .ready(_, let v) = cellProvider(c), v != slots[i].version { break }    // du lieu day du hon vua co
                    continue
                case .free, .sending: break
                }
                if slots[i].tries >= 5 { continue }
                if load(c, slot: i, maxWrite: maxWrite) { return true }
                continue
            }
            switch cellProvider(c) {
            case .pending: continue
            case .empty: emptyCells.insert(c); continue
            case .ready:
                guard let i = freeSlot() else { return false }
                if let old = slots[i].cell { slotOf[old] = nil }
                slots[i].cell = c
                slots[i].tries = 0
                slotOf[c] = i
                if load(c, slot: i, maxWrite: maxWrite) { return true }
            }
        }
        return false
    }
    private func load(_ c: CellID, slot i: Int, maxWrite: Int) -> Bool {
        guard case .ready(let blob, let v) = cellProvider(c) else { return false }
        if slots[i].tries > 0 { stats.resends += 1 }
        slots[i].gen &+= 1
        slots[i].version = v
        slots[i].tries += 1
        slots[i].state = .sending
        guard let p = Nav3Wire.tile(session: session, slot: UInt8(i), gen: slots[i].gen, blob: blob, maxWrite: maxWrite) else {
            slots[i].tries = 99
            return false
        }
        parts = p
        partAt = 0
        job = .tile(i)
        return true
    }
    /// Ngan trong, hoac ngan giu o khong con can nua.
    private func freeSlot() -> Int? {
        if let i = slots.firstIndex(where: { $0.cell == nil }) { return i }
        return slots.firstIndex { s in s.cell.map { !wantedSet.contains($0) } ?? true }
    }

    // MARK: Chon o can co

    /// Cac o quanh xe va doc tuyen phia truoc, xep theo do can: gan xe nhat truoc. radius: ban kinh nhin thay quanh xe (m).
    static func cells(around p: Vec2, route r: Nav3Route?, s: Double?, ahead: Double = 9000, radius: Double = 520, side: Double = 300, limit: Int = Nav3Wire.slots) -> [CellID] {
        var score: [CellID: Double] = [:]
        func add(_ c: Vec2, _ rad: Double, _ base: Double) {
            let a = CellID.containing(Vec2(c.x - rad, c.y - rad)), b = CellID.containing(Vec2(c.x + rad, c.y + rad))
            for x in a.x...b.x {
                for y in a.y...b.y {
                    let id = CellID(x: x, y: y)
                    // khoang cach tu diem toi hinh chu nhat cua o
                    let x0 = Double(x) * CellID.size, y0 = Double(y) * CellID.size
                    let dx = max(0, max(x0 - c.x, c.x - x0 - CellID.size)), dy = max(0, max(y0 - c.y, c.y - y0 - CellID.size))
                    let d = (dx * dx + dy * dy).squareRoot()
                    if d > rad { continue }
                    let v = base + d * 1.6
                    if v < score[id] ?? .infinity { score[id] = v }
                }
            }
        }
        add(p, radius, 0)
        if let r = r, let s0 = s {
            var q = s0 + 100
            let end = min(r.length, s0 + ahead)
            while q < end {
                add(r.point(at: q), side, q - s0)
                q += 120
            }
            if end >= r.length - 1 { add(r.point(at: r.length), side, r.length - s0) }
        }
        return score.sorted { $0.value != $1.value ? $0.value < $1.value : ($0.key.x, $0.key.y) < ($1.key.x, $1.key.y) }.prefix(limit).map { $0.key }
    }
}

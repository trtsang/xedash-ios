import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Dich vu chi duong Valhalla tren du lieu OpenStreetMap (may chu cong cong cua FOSSGIS, app Android cung dung).
/// - Duong cho XE MAY (cai dat "Tránh đường cấm xe máy", mac dinh bat): nguon chinh. Apple Maps chi tinh duong cho o to, khong biet duong cam xe may.
/// - Cai dat do tat: chi la du phong khi Apple Maps khong tra loi, hoac khi vua lo cho re ma Apple bat quay dau (Valhalla nhan duoc HUONG xe dang chay).
enum Valhalla {
    static let url = "https://valhalla1.openstreetmap.de/route"
    /// Chi dung khi kiem tra tren may tinh. nil = mat mang; JSON co "error_code" = may chu bao loi.
    static var testFetch: ((Data) -> Data?)?

    enum Vehicle { case car, bike }

    struct Answer {
        var route: Nav3RouteInput
        /// Phan tuyen nam tren duong cao toc: so met + diem lay mau doc cac doan do (de bat may chu tranh ra o lan hoi sau).
        var motorwayM = 0.0
        var motorway: [(lat: Double, lon: Double)] = []
    }
    enum Reply {
        case ok(Answer)
        case noPath                 // may chu tra loi ro rang: khong co duong
        case failed(String)         // mat mang, may chu ban, du lieu hong: nen hoi lai sau
    }

    // MARK: Hoi duong

    /// Duong cho XE MAY. Kieu tinh "motorcycle" khong vao duong ghi cam xe may (duong tren cao, lan / duong chi danh cho o to...).
    /// Rieng CAO TOC thi may chu van cho mo to di neu duong chua ghi bien cam, nen phai tu xem lai: con doan cao toc thi hoi lai va bat tranh doan do.
    static func bikeRoute(from a: (lat: Double, lon: Double), heading: Double?, to b: (lat: Double, lon: Double), destination: String,
                          avoidToll: Bool, english: Bool, timeout: Double) async -> Reply {
        let end = Date().addingTimeInterval(timeout)
        var avoid: [(lat: Double, lon: Double)] = [], best: Answer?
        for turn in 0..<3 {
            let left = end.timeIntervalSinceNow
            if turn > 0, left < 1.5 { break }
            let q = body(from: a, heading: heading, to: b, vehicle: .bike, avoidHighway: true, avoidToll: avoidToll, exclude: avoid, english: english)
            switch await ask(q, destination: destination, english: english, timeout: max(1.5, left)) {
            case .ok(let r):
                if best == nil || r.motorwayM < best!.motorwayM { best = r }
                if r.motorwayM < 1 { return .ok(r) }
                let all = avoid + r.motorway, n = min(all.count, maxExclude)
                avoid = (0..<n).map { all[$0 * all.count / n] }         // qua nhieu diem thi lay thua deu, khong bo han mot dau
            case .noPath:
                return best.map { .ok($0) } ?? .noPath          // tranh them thi het duong: dung cai it cao toc nhat da co
            case .failed(let why):
                return best.map { .ok($0) } ?? .failed(why)
            }
        }
        return best.map { .ok($0) } ?? .failed("quá lâu không trả lời")
    }

    /// Duong cho O TO (du phong cho Apple Maps).
    static func route(from a: (lat: Double, lon: Double), heading: Double?, to b: (lat: Double, lon: Double), destination: String,
                      avoidHighway: Bool, avoidToll: Bool, english: Bool, timeout: Double = 6) async -> Nav3RouteInput? {
        let q = body(from: a, heading: heading, to: b, vehicle: .car, avoidHighway: avoidHighway, avoidToll: avoidToll, english: english)
        if case .ok(let r) = await ask(q, destination: destination, english: english, timeout: timeout) { return r.route }
        return nil
    }

    static let maxExclude = 45                  // may chu nhan toi da 50 diem can tranh

    static func body(from a: (lat: Double, lon: Double), heading: Double?, to b: (lat: Double, lon: Double), vehicle: Vehicle,
                     avoidHighway: Bool, avoidToll: Bool, exclude: [(lat: Double, lon: Double)] = [], english: Bool) -> Data? {
        var p: [String: Any] = ["lat": a.lat, "lon": a.lon, "type": "break"]
        if let h = heading, h.isFinite {
            p["heading"] = (Int(h.rounded()) % 360 + 360) % 360
            p["heading_tolerance"] = 80
        }
        let costing = vehicle == .bike ? "motorcycle" : "auto"
        var opt: [String: Any] = [:]
        if vehicle == .bike {
            // KHONG gui use_highways = 0 cho xe may: no phat ca quoc lo (highway=trunk), xe may lai duoc di quoc lo -> se bi dua di vong duong nho.
            opt["top_speed"] = 70
        } else if avoidHighway {
            opt["use_highways"] = 0.0
        }
        if avoidToll { opt["use_tolls"] = 0.0 }
        var o: [String: Any] = [
            "locations": [p, ["lat": b.lat, "lon": b.lon, "type": "break"]],
            "costing": costing, "costing_options": [costing: opt],
            "directions_options": ["units": "kilometers", "language": english ? "en-US" : "vi-VN"],
        ]
        if !exclude.isEmpty { o["exclude_locations"] = exclude.map { ["lat": $0.lat, "lon": $0.lon] } }
        return try? JSONSerialization.data(withJSONObject: o)
    }

    /// May chu cong cong chi nhan 1 cau hoi moi giay: cac lan hoi lien tiep tu cach nhau ra.
    private actor Gate {
        private var next = Date.distantPast
        func pass() async {
            let now = Date(), at = max(now, next)
            next = at.addingTimeInterval(1.05)
            let wait = at.timeIntervalSince(now)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
        }
    }
    private static let gate = Gate()

    static func ask(_ q: Data?, destination: String, english: Bool, timeout: Double) async -> Reply {
        guard let q = q, let u = URL(string: url) else { return .failed("yêu cầu hỏng") }
        if let t = testFetch {
            guard let d = t(q) else { return .failed("mất mạng") }
            return read(status: 200, d, destination: destination, english: english)
        }
        let end = Date().addingTimeInterval(timeout)
        while true {
            await gate.pass()
            let left = end.timeIntervalSinceNow
            guard left > 0.5 else { return .failed("quá lâu không trả lời") }
            var r = URLRequest(url: u, timeoutInterval: left)
            r.httpMethod = "POST"
            r.httpBody = q
            r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            r.setValue("TTSDash (iOS; e-bike display; github.com/trtsang/xedash-ios)", forHTTPHeaderField: "User-Agent")
            let (code, d) = await load(r)
            if code == 429, end.timeIntervalSinceNow > 2 { continue }      // hoi qua nhanh: Gate cho them 1 giay roi hoi lai
            guard let d = d else { return .failed(code == 0 ? "mất mạng" : "HTTP \(code)") }
            return read(status: code, d, destination: destination, english: english)
        }
    }

    private static func load(_ r: URLRequest) async -> (Int, Data?) {
        await withCheckedContinuation { (c: CheckedContinuation<(Int, Data?), Never>) in
            URLSession.shared.dataTask(with: r) { d, resp, _ in c.resume(returning: ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)) }.resume()
        }
    }

    // MARK: Doc ket qua

    /// 170: hai dau nam o hai vung khong noi voi nhau, 171: khong co duong nao di duoc gan diem do, 442: khong co duong di.
    private static let noPathCodes: Set<Int> = [170, 171, 442]

    static func read(status: Int, _ d: Data, destination: String, english: Bool) -> Reply {
        if let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], o["error_code"] != nil {
            let k = int(o["error_code"])
            return noPathCodes.contains(k) ? .noPath : .failed("máy chủ báo lỗi \(k)")
        }
        guard status == 200 else { return .failed("HTTP \(status)") }
        guard let r = answer(d, destination: destination, english: english) else { return .failed("không đọc được trả lời") }
        return .ok(r)
    }

    static func parse(_ d: Data, destination: String) -> Nav3RouteInput? { answer(d, destination: destination, english: false)?.route }

    static func answer(_ d: Data, destination: String, english: Bool) -> Answer? {
        guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let trip = o["trip"] as? [String: Any], let legs = trip["legs"] as? [[String: Any]] else { return nil }
        var lat: [Double] = [], lon: [Double] = []
        struct Raw { var at: Int; var type: Int; var name: String; var exit: Int; var length: Double; var motorway: Bool; var said: Double }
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
                raw.append(Raw(at: index[i], type: int(m["type"]), name: name(m, english: english), exit: int(m["roundabout_exit_count"]),
                               length: dbl(m["length"]) * 1000, motorway: (m["highway"] as? NSNumber)?.boolValue ?? false,
                               said: m["bearing_before"] != nil && m["bearing_after"] != nil ? Poly.turn(dbl(m["bearing_before"]), dbl(m["bearing_after"])) : 0))
            }
        }
        guard lat.count >= 2, !raw.isEmpty else { return nil }
        let f = EnuFrame(lat: lat[0], lon: lon[0])
        let p = (0..<lat.count).map { Vec2(f.x(lon[$0]), f.y(lat[$0])) }
        var along = [0.0]
        for i in 1..<p.count { along.append(along[i - 1] + Poly.dist(p[i - 1], p[i])) }
        var mans: [Nav3Man] = []
        for (k, m) in raw.enumerated() {
            if m.at >= p.count - 1 || (4...6).contains(m.type) { continue }
            let next = (k + 1 < raw.count ? along[raw[k + 1].at] : along[p.count - 1]) - along[m.at]
            let bend = m.at > 0 ? TurnText.angle(p, at: m.at) : 0
            guard let t = turn(m.type, near: bend, far: farAngle(p, at: m.at, next: next), said: m.said) else {      // khong phai cho re: chi doi ten duong
                if !m.name.isEmpty { mans.append(Nav3Man(index: m.at, type: NavTurn.none, name: m.name)) }
                continue
            }
            var n = Nav3Man(index: m.at, type: t, angle: Int(bend.rounded()), name: m.name)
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
        var r = Nav3RouteInput(lat: lat, lon: lon, steps: [], destination: destination, totalM: along[p.count - 1], timeS: dbl(sum?["time"]))
        r.mans = mans
        var out = Answer(route: r)
        for (k, m) in raw.enumerated() where m.motorway {
            let a = m.at, b = k + 1 < raw.count ? raw[k + 1].at : p.count - 1
            guard b > a else { continue }
            let len = along[b] - along[a]
            out.motorwayM += len
            // Lay mau deu doc doan cao toc (khong lay o hai dau: do la cho noi voi duong thuong)
            let n = max(3, min(12, Int(len / 500)))
            var i = a + 1
            for j in 1...n {
                let s = along[a] + len * Double(j) / Double(n + 1)
                while i < b, along[i] < s { i += 1 }
                let t = min(1, max(0, (s - along[i - 1]) / max(0.01, along[i] - along[i - 1])))
                out.motorway.append((lat: lat[i - 1] + (lat[i] - lat[i - 1]) * t, lon: lon[i - 1] + (lon[i] - lon[i - 1]) * t))
            }
        }
        // May chu noi co cao toc ma khong chi ra doan nao: van phai coi la chua sach
        if out.motorwayM == 0, (sum?["has_highway"] as? NSNumber)?.boolValue == true { out.motorwayM = 1 }
        return out
    }

    /// Ten de bao o cho re. Uu tien ten ngay TAI cho re, ten duong that truoc ma so ("Đường Hồ Tùng Mậu" roi moi toi "QL.32");
    /// duong dan khong ten thi lay bien chi huong.
    static func name(_ m: [String: Any], english: Bool) -> String {
        for k in ["begin_street_names", "street_names"] {
            let list = (m[k] as? [String] ?? []).filter { !$0.isEmpty }
            if let s = list.first(where: { !isRef($0) }) ?? list.first { return TurnText.tidy(s) }
        }
        guard let sign = m["sign"] as? [String: Any] else { return "" }
        func first(_ k: String) -> String? { (sign[k] as? [[String: Any]])?.compactMap { $0["text"] as? String }.first { !$0.isEmpty } }
        if let s = first("exit_branch_elements") ?? first("guide_branch_elements") { return TurnText.tidy(s) }
        if let s = first("exit_toward_elements") ?? first("guide_toward_elements") { return english ? s : "hướng \(s)" }
        return first("exit_name_elements") ?? ""
    }
    /// "QL.32", "CT.01", "AH1", "ĐT.406": ma so duong, khong phai ten.
    static func isRef(_ s: String) -> Bool { s.count <= 9 && !s.contains(" ") && s.contains { $0.isNumber } }

    /// Huong duong 45...100 m SAU cho re so voi huong vao (do, duong = phai). nil: cho re ke tiep qua gan nen khong so duoc.
    /// Nga tu rong thi 20-40 m dau con di thang, qua do moi thay re.
    static func farAngle(_ p: [Vec2], at i: Int, next: Double) -> Double? {
        guard i > 0, next > 110 else { return nil }
        let b0 = TurnText.walk(p, from: i, dir: -1, dist: 28), b1 = TurnText.walk(p, from: i, dir: -1, dist: 4)
        let f0 = TurnText.walk(p, from: i, dir: 1, dist: 45), f1 = TurnText.walk(p, from: i, dir: 1, dist: 100)
        if Poly.dist(b0, b1) < 0.5 || Poly.dist(f0, f1) < 5 { return nil }
        return Poly.turn(Poly.bearing(b0, b1), Poly.bearing(f0, f1))
    }

    /// Ma maneuver cua Valhalla + goc re (do, duong = phai) -> cho re. nil = di tiep, khong phai re.
    /// near: goc do tren tuyen trong 28 m hai ben; far: xem farAngle; said: goc may chu bao ngay tai nut giao.
    static func turn(_ t: Int, near a: Double, far: Double? = nil, said: Double = 0) -> NavTurn? {
        func pick(_ side: Double, _ l: NavTurn, _ r: NavTurn) -> NavTurn { side > 0 ? r : l }
        /// May chu dat ten theo vai met dau sau nut giao: chi lach mot doan ngan roi chay thang tiep cung bi goi la "rẽ" (vi du nut Mai Dich,
        /// Ho Tung Mau -> Xuan Thuy: "Turn left" ma duong chi lech dan sang trai). Lay goc lon hon giua ngay tai nut va 45...100 m sau do de goi cho dung.
        func turnTo(_ side: Double) -> NavTurn {
            if a * side >= 40 { return pick(side, .left, .right) }
            guard let f = far else { return pick(side, .left, .right) }
            let e = max(a * side, f * side)
            return e < 24 ? pick(side, .keepLeft, .keepRight) : (e < 50 ? pick(side, .slightLeft, .slightRight) : pick(side, .left, .right))
        }
        func bear(_ side: Double) -> NavTurn {
            if a * side >= 62 { return pick(side, .left, .right) }
            if let f = far, max(a * side, f * side) < 15 { return pick(side, .keepLeft, .keepRight) }
            return pick(side, .slightLeft, .slightRight)
        }
        /// Duong dan / loi ra: re that su thi bao "rẽ", chi tach nhe thi bao "giữ bên".
        func ramp(_ side: Double) -> NavTurn {
            if a * side >= 48 { return TurnText.fromAngle(a) }
            if let f = far, said * side >= 48, f * side >= 48 { return pick(side, .left, .right) }
            return pick(side, .keepLeft, .keepRight)
        }
        switch t {
        case 9: return bear(1)
        case 10: return turnTo(1)
        case 11: return .sharpRight
        case 12: return .uTurnRight
        case 13: return .uTurn
        case 14: return .sharpLeft
        case 15: return turnTo(-1)
        case 16: return bear(-1)
        case 18, 20: return ramp(1)
        case 19, 21: return ramp(-1)
        case 23, 37: return .keepRight
        case 24, 38: return .keepLeft
        case 26: return .roundabout
        // "Đi tiếp" / "nhập vào" nhung duong gap khuc ro rang: van bao re, khong thi nguoi lai chay lo
        case 7, 8, 17, 22, 25: return abs(a) < 48 ? nil : TurnText.fromAngle(a)
        default: return nil
        }
    }

    private static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
    private static func dbl(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    /// Duong ma hoa kieu Google. Valhalla 6 so le, VIETMAP 5 so le (scale 1e5).
    static func decode(_ s: String, scale: Double = 1e6) -> [(Double, Double)] {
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
            guard abs(Double(la)) <= 90 * scale, abs(Double(lo)) <= 180 * scale else { break }
            out.append((Double(la) / scale, Double(lo) / scale))
        }
        return out
    }
}

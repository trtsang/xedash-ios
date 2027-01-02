import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// VIETMAP Maps API: tim dia diem + duong cho xe may o Viet Nam. Chi dung khi nguoi dung da dan khoa "Services key" trong Cai dat.
/// Tai lieu: maps.vietmap.vn/docs (Autocomplete v4, Place v4, Route v4). Khoa nam trong dia chi -> KHONG BAO GIO ghi dia chi vao nhat ky.
enum VietMap {
    static let base = "https://maps.vietmap.vn/api/"
    /// Chi dung khi kiem tra tren may tinh: nhan dia chi, tra (ma HTTP, du lieu). Ma 0 = mat mang.
    static var testFetch: ((URL) -> (Int, Data?))?

    /// Cach goi: khoa rieng cua nguoi dung, hoac may chu TTS Dash giu khoa chung (moi thiet bi mot the phien).
    enum Access: Equatable {
        case key(String)
        case server(base: String, token: String)
        var isServer: Bool { if case .server = self { return true }; return false }
    }

    struct Hit: Equatable {
        var ref: String
        var name: String
        var address: String
        var km: Double?
    }
    struct Place: Equatable {
        var name: String
        var lat: Double, lon: Double
    }
    enum Failure: Error, Equatable {
        case offline, badKey, inactive, usedUp, quota, busy, noPath, server(Int), unreadable
        /// Khoa: chu tieng Viet, giao dien tu dich
        var text: String {
            switch self {
            case .offline: return "Không kết nối được VIETMAP."
            case .badKey: return "VIETMAP báo khóa sai."
            case .inactive: return "Mã kích hoạt không đúng, đã hết hạn hoặc đã bị khóa."
            case .usedUp: return "Thiết bị đã dùng hết lượt tìm đường của hôm nay."
            case .quota: return "VIETMAP báo hết lượt, hoặc khóa chưa được bật dịch vụ này (phải dùng Services key, không phải Tilemap key)."
            case .busy: return "VIETMAP đang bận, thử lại sau."
            case .noPath: return "VIETMAP không tìm được đường cho xe máy."
            case .server, .unreadable: return "VIETMAP trả lời lỗi."
            }
        }
    }

    // MARK: Goi may chu

    static func request(_ path: String, _ items: [(String, String)], _ access: Access, timeout: Double) -> URLRequest? {
        // URLComponents de nguyen dau "+" -> may chu hieu la dau cach: tu ma hoa het
        func esc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: asciiOk) ?? "" }
        func join(_ a: [(String, String)]) -> String { a.map { "\($0.0)=\(esc($0.1))" }.joined(separator: "&") }
        switch access {
        case .key(let k):
            return URL(string: base + path + "?" + join(items + [("apikey", k)])).map { URLRequest(url: $0, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout) }
        case .server(let b, let token):
            guard let u = URL(string: b + "/v1/" + path.replacingOccurrences(of: "/v4", with: "") + "?" + join(items)) else { return nil }
            var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            return r
        }
    }
    private static let asciiOk = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,")

    private static func get(_ path: String, _ items: [(String, String)], _ access: Access, timeout: Double) async -> Result<Data, Failure> {
        guard let r = request(path, items, access, timeout: timeout), let u = r.url else { return .failure(.unreadable) }
        let (code, d): (Int, Data?)
        if let t = testFetch { (code, d) = t(u) } else {
            (code, d) = await withCheckedContinuation { (c: CheckedContinuation<(Int, Data?), Never>) in
                session.dataTask(with: r) { d, resp, _ in c.resume(returning: ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)) }.resume()
            }
        }
        switch code {
        case 200: return d.map { .success($0) } ?? .failure(.unreadable)
        case 0: return .failure(.offline)
        case 401, 403: return .failure(access.isServer ? .inactive : .badKey)
        case 402: return .failure(.usedUp)
        case 423: return .failure(.quota)
        case 429: return .failure(.busy)
        default: return .failure(.server(code))
        }
    }
    /// Khong luu dia chi co khoa xuong bo nho dem tren dia. timeoutIntervalForResource: chan ca truong hop du lieu nho giot mai khong xong.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForResource = 15
        return URLSession(configuration: c)
    }()

    // MARK: Kich hoat

    struct Activation: Equatable { var token: String; var until: String }
    /// Doi ma kich hoat (in tren the trong hop) lay the phien cua may nay.
    static func activate(base b: String, code: String, device: String) async -> Result<Activation, Failure> {
        guard let u = URL(string: b + "/v1/activate") else { return .failure(.unreadable) }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code, "device": device])
        let (c, d): (Int, Data?)
        if let t = testFetch { (c, d) = t(u) } else {
            (c, d) = await withCheckedContinuation { (k: CheckedContinuation<(Int, Data?), Never>) in
                session.dataTask(with: r) { d, resp, _ in k.resume(returning: ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)) }.resume()
            }
        }
        if c == 0 { return .failure(.offline) }
        if c == 429 { return .failure(.busy) }
        if (400...499).contains(c) { return .failure(.inactive) }
        guard c == 200, let o = d.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any], let t = o["token"] as? String, !t.isEmpty else { return .failure(c == 200 ? .unreadable : .server(c)) }
        return .success(Activation(token: t, until: o["until"] as? String ?? ""))
    }
    /// "ttsd 7k2m-9qxf 4hrt" -> "TTSD-7K2M-9QXF-4HRT"
    static func tidyCode(_ s: String) -> String {
        let a = s.uppercased().unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }.map(Character.init)
        return stride(from: 0, to: a.count, by: 4).map { String(a[$0..<min(a.count, $0 + 4)]) }.joined(separator: "-")
    }

    // MARK: Tim dia diem

    static func search(_ text: String, near: (lat: Double, lon: Double)?, access: Access, timeout: Double = 6) async -> Result<[Hit], Failure> {
        var q = [("text", text), ("display_type", "1")]
        if let n = near { q.append(("focus", coord(n))) }
        switch await get("autocomplete/v4", q, access, timeout: timeout) {
        case .failure(let f): return .failure(f)
        case .success(let d):
            guard let a = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return .failure(.unreadable) }
            return .success(a.compactMap { o in
                guard let ref = o["ref_id"] as? String, !ref.isEmpty else { return nil }
                let show = text_(o["display"]), name = text_(o["name"])
                return Hit(ref: ref, name: name.isEmpty ? show : name, address: text_(o["address"]), km: (o["distance"] as? NSNumber)?.doubleValue)
            })
        }
    }

    static func place(_ h: Hit, access: Access, timeout: Double = 8) async -> Result<Place, Failure> {
        switch await get("place/v4", [("refid", h.ref)], access, timeout: timeout) {
        case .failure(let f): return .failure(f)
        case .success(let d):
            guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let la = (o["lat"] as? NSNumber)?.doubleValue,
                  let lo = (o["lng"] as? NSNumber)?.doubleValue, abs(la) <= 90, abs(lo) <= 180, la != 0 || lo != 0 else { return .failure(.unreadable) }
            return .success(Place(name: h.name, lat: la, lon: lo))
        }
    }

    // MARK: Duong cho xe may

    static func route(from a: (lat: Double, lon: Double), heading: Double?, to b: (lat: Double, lon: Double), destination: String,
                      access: Access, timeout: Double) async -> Result<Nav3RouteInput, Failure> {
        var q = [("point", coord(a)), ("point", coord(b)), ("vehicle", "motorcycle"), ("points_encoded", "true")]
        if let h = heading, h.isFinite { q.append(("heading", String((Int(h.rounded()) % 360 + 360) % 360))) }
        switch await get("route/v4", q, access, timeout: timeout) {
        case .failure(let f): return .failure(f)
        case .success(let d): return read(d, destination: destination)
        }
    }

    static func read(_ d: Data, destination: String) -> Result<Nav3RouteInput, Failure> {
        guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return .failure(.unreadable) }
        switch o["code"] as? String ?? "OK" {
        case "OK": break
        case "ZERO_RESULTS": return .failure(.noPath)
        case "OVER_DAILY_LIMIT": return .failure(.quota)
        default: return .failure(.server(200))
        }
        guard let path = (o["paths"] as? [[String: Any]])?.first else { return .failure(.noPath) }
        guard let s = path["points"] as? String else { return .failure(.unreadable) }
        // Ma hoa 5 so le. Bo diem trung nhau, nho lai diem goc -> diem moi
        var lat: [Double] = [], lon: [Double] = [], index: [Int] = []
        for (la6, lo6) in Valhalla.decode(s, scale: 1e5) {
            if let l = lat.last, let m = lon.last, abs(l - la6) < 1e-7, abs(m - lo6) < 1e-7 { index.append(lat.count - 1); continue }
            lat.append(la6); lon.append(lo6)
            index.append(lat.count - 1)
        }
        guard lat.count >= 2 else { return .failure(.unreadable) }
        let f = EnuFrame(lat: lat[0], lon: lon[0])
        let p = (0..<lat.count).map { Vec2(f.x(lon[$0]), f.y(lat[$0])) }
        var along = [0.0]
        for i in 1..<p.count { along.append(along[i - 1] + Poly.dist(p[i - 1], p[i])) }

        struct Raw { var at: Int; var sign: Int; var name: String; var text: String; var exit: Int; var length: Double }
        var raw: [Raw] = []
        for m in path["instructions"] as? [[String: Any]] ?? [] {
            guard let iv = m["interval"] as? [NSNumber], let first = iv.first?.intValue, first >= 0, first < index.count else { continue }
            let t = text_(m["text"])
            raw.append(Raw(at: index[first], sign: (m["sign"] as? NSNumber)?.intValue ?? 0, name: TurnText.tidy(text_(m["street_name"])), text: t,
                           exit: (m["exit_number"] as? NSNumber)?.intValue ?? exitNumber(t), length: (m["distance"] as? NSNumber)?.doubleValue ?? 0))
        }
        guard !raw.isEmpty else { return .failure(.unreadable) }
        var mans: [Nav3Man] = []
        for (k, m) in raw.enumerated() {
            if m.at >= p.count - 1 || m.sign == 4 || m.sign == 5 { continue }
            let next = (k + 1 < raw.count ? along[raw[k + 1].at] : along[p.count - 1]) - along[m.at]
            let bend = m.at > 0 ? TurnText.angle(p, at: m.at) : 0
            // Buoc dau tien (ngay cho xuat phat) khong phai cho re
            let t = m.at == 0 ? nil : Valhalla.turn(valhallaType(m.sign), near: bend, far: Valhalla.farAngle(p, at: m.at, next: next))
            guard let turn = t else {
                if !m.name.isEmpty { mans.append(Nav3Man(index: m.at, type: NavTurn.none, name: m.name)) }
                continue
            }
            var n = Nav3Man(index: m.at, type: turn, angle: Int(bend.rounded()), name: m.name)
            if turn == .roundabout {
                n.exitNo = max(0, min(9, m.exit))
                n.angle = Int(TurnText.roundaboutAngle(p, at: m.at, stepLength: m.length + 60).rounded())
            }
            mans.append(n)
        }
        mans.append(Nav3Man(index: p.count - 1, type: .arrive, name: destination))
        var r = Nav3RouteInput(lat: lat, lon: lon, steps: [], destination: destination, totalM: along[p.count - 1],
                               timeS: ((path["time"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        r.mans = mans
        return .success(r)
    }

    /// Ma "sign" -> ma cho re cua Valhalla (dung chung phan goi ten theo goc re that).
    /// Tai lieu VIETMAP khong in bang ma (chi dan toi mot ban ve); dinh dang tra loi giong het GraphHopper nen dung bang ma cua GraphHopper.
    /// Ma la: coi nhu "di tiep", duong gap khuc ro thi van bao re theo hinh dang tuyen.
    static func valhallaType(_ sign: Int) -> Int {
        switch sign {
        case -98, -8: return 13
        case 8: return 12
        case -7: return 24
        case 7: return 23
        case -3: return 14
        case 3: return 11
        case -2: return 15
        case 2: return 10
        case -1: return 16
        case 1: return 9
        case 6: return 26
        default: return 8
        }
    }

    /// "... đi theo lối ra thứ 2" -> 2. Khong ro -> 0.
    static func exitNumber(_ s: String) -> Int {
        let l = s.lowercased()
        for k in ["lối ra thứ ", "lối ra số ", "lối ra "] {
            if let r = l.range(of: k), let n = Int(l[r.upperBound...].prefix { $0.isNumber }), (1...9).contains(n) { return n }
        }
        return 0
    }

    private static func coord(_ c: (lat: Double, lon: Double)) -> String { String(format: "%.6f,%.6f", c.lat, c.lon) }
    private static func text_(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

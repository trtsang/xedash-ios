import CoreBluetooth
import Foundation
import UIKit

/// Bai dang phat do board bao (notify 0x03 tren ACTION). Chu giu nguyen UTF-8 (board khong doi ve ASCII) de tim anh bia.
struct NowPlaying: Equatable {
    var key: UInt32
    var title: String
    var artist: String
    var album: String
    var durationSec: Int
    var playing: Bool
}

/// CRC-32 (zlib), board dung de kiem tra anh nhan duoc co nguyen ven khong.
enum Crc32 {
    private static let table: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c = c >> 1
                }
            }
            t[i] = c
        }
        return t
    }()

    static func of(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data {
            let idx = Int((c ^ UInt32(b)) & 0xFF)
            c = table[idx] ^ (c >> 8)
        }
        return c ^ 0xFFFFFFFF
    }
}

/// Tim anh bia cho bai dang phat roi gui xuong board.
///
/// iOS KHONG dua anh bia cua ung dung nhac cho thiet bi Bluetooth ngoai: Apple Media Service (kenh board dung de dieu khien nhac)
/// chi co ten bai / nghe si / album. Vi vay board bao ten bai cho app nay (ACTION 0x03), app tim anh tren internet
/// (iTunes Search cua Apple, khong thay thi Deezer), cat vuong, thu nho 196x196, nen JPEG nho (< 24 KB) roi gui qua kenh ART.
/// Can app dang chay (ke ca chay nen) va co mang. Tat duoc trong Cai dat (khong gui ten bai len internet).
final class ArtworkFetcher {
    static let shared = ArtworkFetcher()
    private init() {}

    static let enabledKey = "artLookup"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    weak var ble: BLEManager?

    // Moi trang thai duoi day chi doc/ghi tren luong chinh (BLE delegate chay tren main queue).
    private var fetchedKey: UInt32 = 0
    private var jpeg: Data?
    private var retries = 0
    private var task: Task<Void, Never>?
    private var bg: UIBackgroundTaskIdentifier = .invalid

    // MARK: Su kien tu board

    /// Board bao bai dang phat.
    func handle(_ np: NowPlaying) {
        guard Self.enabled else { return }
        if np.key == 0 || (np.title.isEmpty && np.artist.isEmpty) { return }   // chua biet bai nao
        if np.key == fetchedKey { return }   // da/dang xu ly bai nay (chi doi thoi luong hoac trang thai phat)
        fetchedKey = np.key
        jpeg = nil
        retries = 0
        task?.cancel()
        endBG()
        beginBG()
        AppLog.shared.add("ANH", "Bài mới: \(np.title) - \(np.artist)")
        task = Task { [weak self] in
            let data = await ArtworkFetcher.find(np)
            await MainActor.run { self?.found(np, data) }
        }
    }

    /// Board bao ket qua nhan anh (0 = da hien; xem art_link.h).
    func ack(key: UInt32, status: UInt8) {
        guard key == fetchedKey else { return }
        switch status {
        case 0:
            AppLog.shared.add("ANH", "Board đã hiện ảnh bìa")
            endBG()
        case 3:
            AppLog.shared.add("ANH", "Bài đã đổi, bỏ ảnh cũ")
            endBG()
        case 1, 2, 5:
            if retries < 2 {
                retries += 1
                AppLog.shared.add("ANH", "Board báo lỗi \(status), gửi lại lần \(retries)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self, self.fetchedKey == key else { return }
                    self.upload(key)
                }
            } else {
                AppLog.shared.add("LOI", "Board không nhận được ảnh bìa (mã \(status))")
                endBG()
            }
        default:
            AppLog.shared.add("LOI", "Board từ chối ảnh bìa (mã \(status))")
            endBG()
        }
    }

    /// Mat ket noi / doi board: bo moi thu dang lam (board moi se bao lai bai dang phat khi app bat notify).
    func reset() {
        task?.cancel()
        task = nil
        fetchedKey = 0
        jpeg = nil
        retries = 0
        endBG()
    }

    // MARK: Gui xuong board

    private func found(_ np: NowPlaying, _ data: Data?) {
        guard np.key == fetchedKey else { return }   // bai da doi trong luc tim
        guard let data = data else {
            AppLog.shared.add("ANH", "Không tìm thấy ảnh bìa cho \"\(np.title)\"")
            endBG()
            return
        }
        jpeg = data
        upload(np.key)
    }

    private func upload(_ key: UInt32) {
        guard let data = jpeg, let ble = ble else {
            endBG()
            return
        }
        if ble.sendArt(key: key, jpeg: data) {
            AppLog.shared.add("ANH", "Đang gửi ảnh bìa xuống board (\(data.count / 1024) KB)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in self?.endBG() }   // khong cho ack mai
        } else {
            AppLog.shared.add("ANH", "Chưa gửi được ảnh bìa (mất kết nối hoặc board chưa có kênh ảnh bìa: thử tắt/bật Bluetooth điện thoại)")
            endBG()
        }
    }

    // MARK: Chay nen (iOS cho them ~30 giay de tim + gui anh khi app dang o nen)

    private func beginBG() {
        guard bg == .invalid else { return }
        bg = UIApplication.shared.beginBackgroundTask(withName: "artwork") { [weak self] in self?.endBG() }
    }

    private func endBG() {
        guard bg != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bg)
        bg = .invalid
    }

    // MARK: Tim anh (chay ngoai luong chinh)

    private struct Candidate {
        let title: String
        let artist: String
        let album: String
        let durationMs: Int
        let url: String
    }

    /// Tra ve JPEG 196x196 da nen (< 24 KB), nil neu khong tim thay.
    static func find(_ np: NowPlaying) async -> Data? {
        let ck = cacheKey(np)
        if let d = readCache(ck) { return d }
        guard let url = await lookupURL(np) else { return nil }
        if Task.isCancelled { return nil }
        guard let img = await download(url) else { return nil }
        guard let data = makeJPEG(img) else { return nil }
        writeCache(ck, data)
        return data
    }

    /// Cac cach doc ten bai: nguyen van, phan sau " - " (kieu "Nghe si - Ten bai" cua YouTube), da bo phan trong ngoac.
    private static func titleVariants(_ np: NowPlaying) -> [String] {
        var out: [String] = []
        func add(_ s: String) {
            let n = norm(s)
            if !n.isEmpty && !out.contains(n) { out.append(n) }
        }
        add(np.title)
        for sep in [" - ", " – ", " | "] {
            let parts = np.title.components(separatedBy: sep)
            if parts.count >= 2 {
                add(parts[1])
                add(parts[0])
            }
        }
        return out
    }

    /// Chuoi dung de tim: nghe si + ten bai (bo phan trong ngoac nhu "(Official Video)").
    private static func searchTerm(_ np: NowPlaying) -> String {
        var title = np.title
        for sep in [" - ", " – ", " | "] {
            let parts = title.components(separatedBy: sep)
            if parts.count >= 2 {
                let left = norm(parts[0])
                let artist = norm(np.artist)
                if !artist.isEmpty && !left.isEmpty && (left.contains(artist) || artist.contains(left)) {
                    title = parts[1]
                    break
                }
            }
        }
        if let first = title.components(separatedBy: " | ").first { title = first }   // "Ten bai | Official MV": bo phan sau dau |
        title = stripBrackets(title)
        return (cleanArtist(np.artist) + " " + title).trimmingCharacters(in: .whitespaces)
    }

    /// Bo duoi kieu "- Topic", "Official", "VEVO" ma YouTube / YouTube Music them vao ten kenh.
    private static func cleanArtist(_ a: String) -> String {
        var s = a.trimmingCharacters(in: .whitespaces)
        for suffix in [" - Topic", " Official Channel", " Official", " VEVO", "VEVO"] {
            if s.lowercased().hasSuffix(suffix.lowercased()) {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return s
    }

    private static func stripBrackets(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\([^)]*\\)|\\[[^\\]]*\\]|\\{[^}]*\\}") else { return s }
        let range = NSRange(location: 0, length: (s as NSString).length)
        return re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: " ")
    }

    /// Chuan hoa de so sanh: chu thuong, bo dau (ke ca d), bo noi dung trong ngoac, chi giu chu va so.
    static func norm(_ s: String) -> String {
        var t = stripBrackets(s).lowercased()
        t = t.replacingOccurrences(of: "đ", with: "d")
        t = t.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        var lastSpace = true
        for ch in t.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) {
                out.unicodeScalars.append(ch)
                lastSpace = false
            } else if !lastSpace {
                out.append(" ")
                lastSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Cham diem tung ung vien theo ten bai, nghe si, album, thoi luong; chi nhan khi du tin cay.
    private static func pick(_ np: NowPlaying, from list: [Candidate]) -> Candidate? {
        let variants = titleVariants(np)
        let na = norm(np.artist)
        let nb = norm(np.album)
        var best: Candidate?
        var bestScore = 0
        for c in list {
            let ct = norm(c.title)
            let ca = norm(c.artist)
            let cb = norm(c.album)
            if ct.isEmpty { continue }
            var score = 0
            if variants.contains(ct) {
                score += 60
            } else if variants.contains(where: { $0.count >= 3 && (ct.contains($0) || $0.contains(ct)) }) {
                score += 35
            } else {
                continue   // ten bai khong khop: bo
            }
            if !na.isEmpty && !ca.isEmpty {
                if ca == na {
                    score += 30
                } else if ca.contains(na) || na.contains(ca) {
                    score += 20
                } else if sharesWord(na, ca) {
                    score += 10
                } else {
                    score -= 25
                }
            }
            if !nb.isEmpty && !cb.isEmpty {
                if cb == nb {
                    score += 15
                } else if cb.contains(nb) || nb.contains(cb) {
                    score += 8
                }
            }
            if np.durationSec > 0 && c.durationMs > 0 {
                let d = abs(c.durationMs / 1000 - np.durationSec)
                if d <= 3 {
                    score += 10
                } else if d > 30 {
                    score -= 10
                }
            }
            if score > bestScore {
                bestScore = score
                best = c
            }
        }
        return bestScore >= 45 ? best : nil
    }

    private static func sharesWord(_ a: String, _ b: String) -> Bool {
        let wa = Set(a.split(separator: " ").map(String.init).filter { $0.count >= 3 })
        let wb = Set(b.split(separator: " ").map(String.init).filter { $0.count >= 3 })
        return !wa.isDisjoint(with: wb)
    }

    private static func lookupURL(_ np: NowPlaying) async -> URL? {
        let term = searchTerm(np)
        if term.isEmpty { return nil }
        var countries: [String] = []
        let region = Locale.current.region?.identifier ?? "US"
        for c in [region, "VN", "US"] where !countries.contains(c) { countries.append(c) }
        for c in countries {
            if Task.isCancelled { return nil }
            if let u = await itunes(np, term: term, country: c) { return u }
        }
        if Task.isCancelled { return nil }
        return await deezer(np)
    }

    private static func getJSON(_ url: URL) async -> [String: Any]? {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("TTSDash/0.11 (xe dien, man hinh phu)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                AppLog.shared.add("ANH", "\(url.host ?? "?"): HTTP \(code)")
                return nil
            }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            AppLog.shared.add("ANH", "\(url.host ?? "?"): \(error.localizedDescription)")
            return nil
        }
    }

    private static func itunes(_ np: NowPlaying, term: String, country: String) async -> URL? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "15"),
            URLQueryItem(name: "country", value: country),
        ]
        guard let url = comps?.url, let json = await getJSON(url), let results = json["results"] as? [[String: Any]] else { return nil }
        var list: [Candidate] = []
        for r in results {
            guard let art = r["artworkUrl100"] as? String else { continue }
            let big = art.replacingOccurrences(of: "100x100", with: "400x400")
            list.append(Candidate(title: r["trackName"] as? String ?? "", artist: r["artistName"] as? String ?? "",
                                  album: r["collectionName"] as? String ?? "", durationMs: r["trackTimeMillis"] as? Int ?? 0, url: big))
        }
        guard let best = pick(np, from: list) else { return nil }
        AppLog.shared.add("ANH", "iTunes (\(country)): \(best.title) - \(best.artist)")
        return URL(string: best.url)
    }

    private static func deezer(_ np: NowPlaying) async -> URL? {
        let term = searchTerm(np)
        var comps = URLComponents(string: "https://api.deezer.com/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "limit", value: "15")]
        guard let url = comps?.url, let json = await getJSON(url), let data = json["data"] as? [[String: Any]] else { return nil }
        var list: [Candidate] = []
        for r in data {
            let album = r["album"] as? [String: Any]
            let artist = r["artist"] as? [String: Any]
            let cover = (album?["cover_big"] as? String) ?? (album?["cover_medium"] as? String) ?? ""
            if cover.isEmpty { continue }
            list.append(Candidate(title: r["title"] as? String ?? "", artist: artist?["name"] as? String ?? "",
                                  album: album?["title"] as? String ?? "", durationMs: (r["duration"] as? Int ?? 0) * 1000, url: cover))
        }
        guard let best = pick(np, from: list) else { return nil }
        AppLog.shared.add("ANH", "Deezer: \(best.title) - \(best.artist)")
        return URL(string: best.url)
    }

    private static func download(_ url: URL) async -> UIImage? {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("TTSDash/0.11 (xe dien, man hinh phu)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200, data.count < 3_000_000 else {
                AppLog.shared.add("ANH", "Tải ảnh: HTTP \(code), \(data.count) byte")
                return nil
            }
            return UIImage(data: data)
        } catch {
            AppLog.shared.add("ANH", "Tải ảnh lỗi: \(error.localizedDescription)")
            return nil
        }
    }

    /// Cat vuong giua, thu nho dung 196x196 pixel (kich thuoc o anh bia tren board), JPEG nen thuong (baseline) < 24 KB.
    static func makeJPEG(_ img: UIImage) -> Data? {
        let side = 196
        guard let cg = img.cgImage else { return nil }
        let w = cg.width
        let h = cg.height
        let s = min(w, h)
        guard s > 0 else { return nil }
        let crop = CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)
        guard let sq = cg.cropping(to: crop) else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        fmt.preferredRange = .standard   // sRGB (board khong doc ICC)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt)
        let out = renderer.image { _ in
            UIImage(cgImage: sq).draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let qualities: [CGFloat] = [0.82, 0.7, 0.58, 0.46, 0.34]
        for q in qualities {
            if let d = out.jpegData(compressionQuality: q), d.count <= 24_000 { return d }
        }
        return nil
    }

    // MARK: Bo nho dem tren dia (tranh tai lai bai nghe nhieu lan)

    private static func cacheKey(_ np: NowPlaying) -> String {
        let s = norm(np.title) + "|" + norm(np.artist) + "|" + norm(np.album)
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 1099511628211
        }
        return String(h, radix: 16)
    }

    private static var cacheDir: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func readCache(_ key: String) -> Data? {
        guard let dir = cacheDir else { return nil }
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(key + ".jpg")), d.count > 100, d.count <= 24_000 else { return nil }
        return d
    }

    private static func writeCache(_ key: String, _ data: Data) {
        guard let dir = cacheDir else { return }
        try? data.write(to: dir.appendingPathComponent(key + ".jpg"), options: .atomic)
        // Giu toi da ~200 anh (moi anh <= 24 KB): xoa bot cai cu nhat
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]), files.count > 200 else { return }
        let sorted = files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return da < db
        }
        for f in sorted.prefix(files.count - 150) { try? fm.removeItem(at: f) }
    }
}

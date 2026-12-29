import Foundation

/// Doc loi chi dan cua MapKit (tieng Viet hoac tieng Anh, tuy ngon ngu may) + hinh dang tuyen -> loai cho re, loi ra vong xuyen, ten duong.
/// Loi chi dan quyet dinh BEN nao; hinh hoc quyet dinh muc do (chech / re / ngoat) va dung thay khi khong doc duoc chu.
enum TurnText {
    struct Parsed: Equatable {
        enum Kind { case unknown, straight, left, right, slightLeft, slightRight, keepLeft, keepRight, uTurn, roundabout, ramp, arrive, arriveLeft, arriveRight }
        var kind: Kind = .unknown
        var exitNo = 0
        var street = ""
    }

    /// Bo dau, chu thuong, "đ" -> "d" (giu nguyen so ky tu de doi chieu duoc voi chuoi goc sau khi chuan hoa NFC).
    static func fold(_ s: String) -> String {
        let t = s.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "đ", with: "d")
        return t.folding(options: .diacriticInsensitive, locale: nil)
    }

    static func parse(_ text: String) -> Parsed {
        var r = Parsed()
        var raw = text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Rẽ phải, sau đó rẽ trái...": chi lay viec dau tien
        for cut in [", sau đó ", " sau đó ", ", rồi ", ", then ", " and then "] {
            if let k = raw.range(of: cut, options: .caseInsensitive), k.lowerBound > raw.startIndex { raw = String(raw[raw.startIndex..<k.lowerBound]) }
        }
        if raw.isEmpty { return r }
        r.street = street(raw)
        // Chi doc huong trong phan TRUOC ten duong ("Rẽ phải vào Đường Bên Trái" van la re phai)
        var head = raw
        if !r.street.isEmpty, let k = raw.range(of: r.street, options: .backwards) { head = String(raw[raw.startIndex..<k.lowerBound]) }
        let t = " " + fold(head).map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined() + " "
        let full = " " + fold(raw).map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined() + " "
        func has(_ keys: String...) -> Bool { keys.contains { t.contains(" " + $0 + " ") } }
        func fullHas(_ keys: String...) -> Bool { keys.contains { full.contains(" " + $0 + " ") } }

        let low = raw.lowercased()          // con dau: "đậu xe" khac "đầu xe"
        if low.contains("đỗ xe") || low.contains("đậu xe") || low.contains("park your") {      // "Chuẩn bị đỗ xe": khong phai cho re
            r.street = ""
            return r
        }
        let left = has("trai", "left"), right = has("phai", "right")
        if fullHas("diem den", "dich den", "destination", "da den", "den noi", "toi noi", "you have arrived", "arrive", "arrived", "arriving", "diem dung") {
            r.kind = fullHas("trai", "left") ? .arriveLeft : (fullHas("phai", "right") ? .arriveRight : .arrive)
            return r
        }
        if has("ra khoi vong xuyen", "roi vong xuyen", "ra khoi bung binh", "ra khoi vong xoay", "exit the roundabout", "leave the roundabout", "exit the traffic circle") {
            r.kind = .slightRight               // dang o trong vong, di ra: Viet Nam chay ben phai nen luon ra ben phai
            return r
        }
        if has("vong xuyen", "bung binh", "vong xoay", "roundabout", "rotary", "traffic circle") {
            r.kind = .roundabout
            r.exitNo = exitNumber(full)
            return r
        }
        if has("quay dau", "quay dau xe", "quay lai", "quay xe", "u turn", "uturn", "make a u turn") {
            r.kind = .uTurn
            return r
        }
        if has("giu ben", "giu lan", "di ve ben", "ben", "nhanh", "lan ben", "keep", "stay", "fork") && !has("re", "queo", "turn") && left != right {
            r.kind = left ? .keepLeft : .keepRight
            return r
        }
        if has("loi ra", "duong dan", "duong nhanh", "duong doc", "exit", "ramp", "nhap", "merge") && !has("re", "queo", "ngoat", "turn") {
            r.kind = left != right ? (left ? .keepLeft : .keepRight) : .ramp
            return r
        }
        let slight = has("chech", "hoi", "nhe", "slight", "slightly", "bear", "veer", "cheo")
        if left != right {
            r.kind = left ? (slight ? .slightLeft : .left) : (slight ? .slightRight : .right)
            return r
        }
        if has("thang", "tiep tuc", "di tiep", "di theo", "di doc", "bat dau", "khoi hanh", "xuat phat", "continue", "straight", "head", "proceed", "follow", "start", "nhap", "merge") {
            r.kind = .straight
        }
        return r
    }

    /// "lối ra thứ hai" / "lối ra số 3" / "2nd exit" / "take the third exit" -> 2 / 3 / 2 / 3. `t` da bo dau, chu thuong, chi con chu + so.
    static func exitNumber(_ t: String) -> Int {
        let vi = ["nhat": 1, "dau": 1, "mot": 1, "hai": 2, "ba": 3, "tu": 4, "bon": 4, "nam": 5, "sau": 6, "bay": 7, "tam": 8, "chin": 9]
        let en = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9]
        let w = t.split(separator: " ").map(String.init)
        for (i, x) in w.enumerated() {
            if x == "ra", i > 0, w[i - 1] == "loi" || w[i - 1] == "nhanh" || w[i - 1] == "duong" {      // loi ra [thu|so] N
                for k in (i + 1)..<min(w.count, i + 4) {
                    if let n = Int(w[k]), n >= 1, n <= 9 { return n }
                    if w[k - 1] == "thu" || w[k - 1] == "ra", let n = vi[w[k]] { return n }
                }
            }
            if x == "exit", i > 0 {                                                                    // 2nd exit / second exit / exit 2
                if let n = en[w[i - 1]] { return n }
                let d = w[i - 1].prefix { $0.isNumber }
                if let n = Int(d), n >= 1, n <= 9 { return n }
                if i + 1 < w.count, let n = Int(w[i + 1]), n >= 1, n <= 9 { return n }
            }
        }
        return 0
    }

    /// Ten duong sau cho re: phan sau tu noi CUOI cung ("Tại vòng xuyến, đi theo lối ra thứ hai vào Đường X" -> X). Rong neu khong co.
    static func street(_ text: String) -> String {
        func after(_ keys: [String]) -> String? {
            var best: Range<String.Index>?
            for k in keys {
                if let r = text.range(of: k, options: [.caseInsensitive, .backwards]), best == nil || r.upperBound > best!.upperBound {
                    if k == " trên ", text[r.upperBound...].lowercased().hasPrefix("cao") { continue }      // "Đường trên cao Vành đai 3" la ten duong
                    best = r
                }
            }
            guard let b = best else { return nil }
            let s = String(text[b.upperBound...])
            return s.isEmpty ? nil : s
        }
        var s = after([" vào ", " onto ", " on to "]) ?? after([" trên ", " on "]) ?? after([" theo ", " along ", " follow "]) ?? after([" tới ", " đến ", " về hướng ", " hướng ", " toward ", " towards ", " to "]) ?? ""
        // bo phan "hướng đi ..." / dau cau o cuoi
        for cut in [" về hướng ", " hướng tới ", " hướng đi ", " toward ", " towards ", ", ", "; "] {
            if let r = s.range(of: cut, options: .caseInsensitive), r.lowerBound > s.startIndex { s = String(s[s.startIndex..<r.lowerBound]) }
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:-–\n"))
        let f = " " + fold(s) + " "
        // khong phai ten duong: "lối ra thứ hai", "bên phải", "điểm đến"...
        for bad in [" loi ra ", " exit ", " ben phai ", " ben trai ", " diem den ", " destination ", " the left ", " the right ", " your left ", " your right ", " duong dan ", " the ramp ", " lan duong ", " vong xuyen ", " bung binh ", " vong xoay ", " roundabout ", " cua ban ", " the route ", " the highlighted route ", " tuyen duong ", " park your ", " lan toi ", " khi co the "] where f.contains(bad) { return "" }
        if ["left", "right", "trai", "phai", "duong", "the road", "road", "ramp"].contains(fold(s)) { return "" }
        return tidy(s)
    }

    /// Rut gon cho vua the bao re: bo chu "Đường" / "Phố" thua, viet tat quoc lo / dai lo.
    static func tidy(_ s0: String) -> String {
        var s = s0
        func strip(_ p: String, _ with: String = "") -> Bool {
            guard s.count > p.count, s.lowercased().hasPrefix(p.lowercased()) else { return false }
            s = with + s.dropFirst(p.count)
            return true
        }
        if strip("Quốc lộ ", "QL") || strip("Tỉnh lộ ", "TL") || strip("Đường tỉnh ", "ĐT") || strip("Đại lộ ", "ĐL ") { return s }
        let low = s.lowercased()
        if low.hasPrefix("đường ") {
            let rest = low.dropFirst("đường ".count)
            // "Đường số 7", "Đường 3 Tháng 2", "Đường D2": giu nguyen chu Đường cho de hieu
            let first = rest.split(separator: " ").first.map(String.init) ?? ""
            if !(first == "số" || first == "trên" || first.contains { $0.isNumber }) { _ = strip("Đường ") }
        } else if low.hasPrefix("phố ") && s.count > 8 {
            _ = strip("Phố ")
        }
        return s
    }

    /// Ghep loi chi dan + goc re do tren tuyen (do, duong = phai) -> loai cho re gui cho board. nil = khong phai cho re (chi doi ten duong).
    static func classify(_ p: Parsed, angle a: Double) -> NavTurn? {
        func byAngle(_ right: Bool) -> NavTurn {
            let m = abs(a), same = right ? a > 0 : a < 0
            if same && m >= 165 { return right ? .uTurnRight : .uTurn }
            if same && m >= 128 { return right ? .sharpRight : .sharpLeft }
            return right ? .right : .left
        }
        switch p.kind {
        case .arrive: return .arrive
        case .arriveLeft: return .arriveLeft
        case .arriveRight: return .arriveRight
        case .roundabout: return .roundabout
        case .uTurn: return a > 90 ? .uTurnRight : .uTurn
        case .keepLeft: return .keepLeft
        case .keepRight: return .keepRight
        case .left: return byAngle(false)
        case .right: return byAngle(true)
        case .slightLeft: return .slightLeft
        case .slightRight: return .slightRight
        case .ramp:
            // Len / xuong duong dan, nhap lan: luon bao, ben nao thi theo hinh dang tuyen
            if abs(a) >= 48 { return fromAngle(a) }
            return abs(a) < 5 ? nil : (a > 0 ? .keepRight : .keepLeft)
        case .straight:
            // Loi chi dan noi di thang nhung duong gap khuc ro rang: van bao re, khong thi nguoi lai chay lo
            return abs(a) < 48 ? nil : fromAngle(a)
        case .unknown:
            return abs(a) < 26 ? nil : fromAngle(a)
        }
    }
    static func fromAngle(_ a: Double) -> NavTurn {
        let m = abs(a), r = a > 0
        if m < 26 { return .straight }
        if m < 52 { return r ? .slightRight : .slightLeft }
        if m < 128 { return r ? .right : .left }
        if m < 160 { return r ? .sharpRight : .sharpLeft }
        return r ? .uTurnRight : .uTurn
    }

    // MARK: Goc re do tren tuyen

    /// Goc re tai diem i: huong vao (day cung 4...28 m truoc) so voi huong ra (4...28 m sau). Cong hai dau mut khong tinh vai met sat giao lo
    /// vi tuyen hay bi bo goc / co doan noi ngan o do.
    static func angle(_ p: [Vec2], at i: Int) -> Double {
        guard i > 0, i < p.count - 1 else { return 0 }
        let b0 = walk(p, from: i, dir: -1, dist: 28), b1 = walk(p, from: i, dir: -1, dist: 4)
        let f0 = walk(p, from: i, dir: 1, dist: 4), f1 = walk(p, from: i, dir: 1, dist: 28)
        if Poly.dist(b0, b1) < 0.5 || Poly.dist(f0, f1) < 0.5 { return 0 }
        return Poly.turn(Poly.bearing(b0, b1), Poly.bearing(f0, f1))
    }
    /// Tong do be lai (do) cua tuyen trong `dist` met ke tu diem i theo huong dir.
    static func bend(_ p: [Vec2], from i: Int, dir: Int, dist: Double) -> Double {
        var sum = 0.0, prev: Double?, a = p[i], d = 6.0
        while d <= dist {
            let b = walk(p, from: i, dir: dir, dist: d)
            if Poly.dist(a, b) < 1 { break }
            let h = Poly.bearing(a, b)
            if let q = prev { sum += abs(Poly.turn(q, h)) }
            prev = h
            a = b
            d += 6
        }
        return sum
    }
    /// Loi "Tại vòng xuyến, đi theo lối ra thứ..." phai bao o cho VAO vong. Neu diem dich vu dua lai la cho RA (truoc no la cung tron, sau no la
    /// duong thang) thi lui ve cho vao.
    static func roundaboutEntry(_ p: [Vec2], at i: Int) -> Int {
        guard i > 1, i < p.count - 1, bend(p, from: i, dir: 1, dist: 72) < 60, bend(p, from: i, dir: -1, dist: 90) > 130 else { return i }
        var k = i, gone = 0.0
        while k > 1, gone < 150 {
            gone += Poly.dist(p[k], p[k - 1])
            k -= 1
            if gone > 25, bend(p, from: k, dir: -1, dist: 30) < 14, bend(p, from: k, dir: 1, dist: 36) > 20 { return k }
        }
        return i
    }
    /// Vong xuyen: goc giua huong vao va huong DUONG RA (tim cho tuyen da ra khoi vong: ba day cung lien tiep gan nhu thang hang).
    static func roundaboutAngle(_ p: [Vec2], at i: Int, stepLength: Double) -> Double {
        guard i > 0, i < p.count - 1 else { return 0 }
        let inA = walk(p, from: i, dir: -1, dist: 30), inB = walk(p, from: i, dir: -1, dist: 6)
        guard Poly.dist(inA, inB) > 1 else { return 0 }
        let hin = Poly.bearing(inA, inB)
        let maxD = min(170, max(30, stepLength - 5))
        var d = 15.0, out = hin
        while d <= maxD {
            let q = (0..<4).map { walk(p, from: i, dir: 1, dist: d + 11 * Double($0)) }
            if Poly.dist(q[0], q[1]) < 1 { break }
            let h = (0..<3).filter { Poly.dist(q[$0], q[$0 + 1]) > 1 }.map { Poly.bearing(q[$0], q[$0 + 1]) }
            out = h[0]
            if h.count == 3, h.dropFirst().allSatisfy({ abs(Poly.turn(h[0], $0)) < 9 }) {      // ca 33 m thang hang: da ra khoi vong
                out = Poly.bearing(q[1], q[3])
                break
            }
            d += 5
        }
        return Poly.turn(hin, out)
    }
    /// Di doc tuyen tu diem i theo huong dir (+1 / -1) mot doan dist met.
    static func walk(_ p: [Vec2], from i: Int, dir: Int, dist: Double) -> Vec2 {
        var k = i, left = dist
        while k + dir >= 0, k + dir < p.count {
            let l = Poly.dist(p[k], p[k + dir])
            if l >= left, l > 0 {
                let t = left / l
                return Vec2(p[k].x + (p[k + dir].x - p[k].x) * t, p[k].y + (p[k + dir].y - p[k].y) * t)
            }
            left -= l
            k += dir
        }
        return p[k]
    }

    /// Mot loi chi dan da dat dung cho: diem tren tuyen noi phai LAM viec do + chieu dai doan duong ngay SAU do.
    struct Step { var index: Int; var text: String; var length: Double }

    /// Dat cac buoc cua MapKit vao dung cho tren tuyen.
    ///
    /// MapKit ghi loi chi dan cho CUOI moi buoc: buoc "Rẽ phải vào B" co hinh dang la doan duong A dan TOI ngã rẽ, het buoc moi re
    /// (vi du trong tai lieu Apple Maps Server API /v1/directions: buoc dau dai 0 m khong co chu, "Turn right onto Howard St" dai 127 m la doan
    /// New Montgomery truoc Howard, "The destination is on your right" dai 633 m la doan cuoi). App ban 0.15 tro ve truoc hieu la dau buoc nen toi
    /// ngã rẽ nao cung hien loi cua ngã rẽ SAU no.
    ///
    /// De chac chan, moi tuyen deu doi chieu ben re trong loi voi hinh dang tuyen o ca hai cho; chi khi dau buoc khop ro hon moi dung dau buoc.
    /// ends[k]: diem cuoi cua buoc k tren tuyen.
    static func place(points p: [Vec2], ends: [Int], texts: [String], lengths: [Double]) -> (steps: [Step], atEnd: Int, atStart: Int, total: Int) {
        let n = min(ends.count, min(texts.count, lengths.count))
        var okEnd = 0, okStart = 0, total = 0
        for k in 0..<n {
            let q = parse(texts[k])
            var side = 0.0
            switch q.kind {
            case .left, .slightLeft: side = -1
            case .right, .slightRight: side = 1
            default: break
            }
            if side == 0 { continue }
            total += 1
            if angle(p, at: ends[k]) * side > 12 { okEnd += 1 }
            if k > 0, angle(p, at: ends[k - 1]) * side > 12 { okStart += 1 }
        }
        let start = okStart >= okEnd + 2 && okStart * 2 > total
        var out: [Step] = []
        for k in 0..<n {
            if start {
                out.append(Step(index: k > 0 ? ends[k - 1] : 0, text: texts[k], length: lengths[k]))
            } else {
                out.append(Step(index: ends[k], text: texts[k], length: k + 1 < n ? lengths[k + 1] : 0))
            }
        }
        return (out, okEnd, okStart, total)
    }

    /// Danh sach chi dan gui cho board: bo cac buoc "đi thẳng" vo ich (chi giu lam moc doi ten duong), gop buoc trung cho, them diem den.
    /// start: diem bat dau that cua tuyen (truoc do la doan noi tu xe toi dau tuyen, khong phai duong that nen khong suy ra cho re o do).
    static func maneuvers(points p: [Vec2], steps: [Step], destination: String, start: Int = 0) -> [Nav3Man] {
        var out: [Nav3Man] = []
        guard p.count >= 2 else { return out }
        for st in steps {
            let q = parse(st.text)
            if q.kind == .arrive || q.kind == .arriveLeft || q.kind == .arriveRight { continue }      // diem den them o cuoi
            var i = max(0, min(p.count - 1, st.index))
            if i <= start {                                                                     // buoc dau: chi lay ten duong
                if !q.street.isEmpty { out.append(Nav3Man(index: i, type: NavTurn.none, name: q.street)) }
                continue
            }
            if i >= p.count - 1 { continue }
            var a = 0.0
            if q.kind == .roundabout {
                i = roundaboutEntry(p, at: i)
                a = roundaboutAngle(p, at: i, stepLength: st.length + 60)
            } else {
                a = angle(p, at: i)
            }
            guard let t = classify(q, angle: a) else {
                if !q.street.isEmpty { out.append(Nav3Man(index: i, type: NavTurn.none, name: q.street)) }
                continue
            }
            out.append(Nav3Man(index: i, type: t, exitNo: q.exitNo, angle: Int(a.rounded()), name: q.street))
        }
        var end = NavTurn.arrive
        if let l = steps.last {
            switch parse(l.text).kind {
            case .arriveLeft: end = .arriveLeft
            case .arriveRight: end = .arriveRight
            default: break
            }
        }
        out.append(Nav3Man(index: p.count - 1, type: end, name: destination))
        return out
    }
}

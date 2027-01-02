// Kiem tra logic chi duong (thu muc TTSDash/Nav3) khong can may anh / Xcode: bash Tests/nav3/run.sh
import Foundation

if CommandLine.arguments.contains("--live") { exit(liveCheck()) }      // hoi may chu that, xem live.swift

var fails = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { fails += 1; print("  SAI (dong \(line)): \(what())") }
}
struct Rng {
    var s: UInt64
    mutating func u() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s >> 11) / 9007199254740992.0 }
}

// MARK: 1. Doc loi chi dan (tieng Viet / tieng Anh)
do {
    typealias K = TurnText.Parsed.Kind
    let cases: [(String, K, Int, String)] = [
        ("Rẽ phải vào Đường Nguyễn Huệ", .right, 0, "Nguyễn Huệ"),
        ("Rẽ trái vào Lê Lợi", .left, 0, "Lê Lợi"),
        ("Rẽ trái", .left, 0, ""),
        ("Tại ngã tư, rẽ phải vào Đường Lê Lợi", .right, 0, "Lê Lợi"),
        ("Rẽ phải vào Hẻm 51 Lê Trọng Tấn", .right, 0, "Hẻm 51 Lê Trọng Tấn"),
        ("Rẽ phải vào Đường số 7", .right, 0, "Đường số 7"),
        ("Rẽ phải vào Đường 3 Tháng 2", .right, 0, "Đường 3 Tháng 2"),
        ("Rẽ phải vào Đường D2", .right, 0, "Đường D2"),
        ("Rẽ nhẹ sang trái vào Quốc lộ 1A", .slightLeft, 0, "QL1A"),
        ("Đi chếch sang phải vào Đường Võ Văn Kiệt về hướng Quận 1", .slightRight, 0, "Võ Văn Kiệt"),
        ("Giữ bên phải để vào Cầu Sài Gòn", .keepRight, 0, "Cầu Sài Gòn"),
        ("Đi theo nhánh bên trái", .keepLeft, 0, ""),
        ("Quay đầu xe", .uTurn, 0, ""),
        ("Quay đầu tại Đường Trường Chinh", .uTurn, 0, ""),
        ("Tại vòng xuyến, đi theo lối ra thứ hai vào Đường Phạm Ngũ Lão", .roundabout, 2, "Phạm Ngũ Lão"),
        ("Tại bùng binh, đi theo lối ra thứ nhất", .roundabout, 1, ""),
        ("Ở vòng xoay, đi lối ra thứ 3 vào Đường Ba Tháng Hai", .roundabout, 3, "Ba Tháng Hai"),
        ("Đi tới vòng xuyến", .roundabout, 0, ""),
        ("Tiếp tục đi trên Đường Cách Mạng Tháng Tám", .straight, 0, "Cách Mạng Tháng Tám"),
        ("Tiếp tục theo Xa lộ Hà Nội", .straight, 0, "Xa lộ Hà Nội"),
        ("Đi thẳng", .straight, 0, ""),
        ("Điểm đến ở bên phải bạn", .arriveRight, 0, ""),
        ("Điểm đến của bạn nằm bên trái", .arriveLeft, 0, ""),
        ("Đến điểm đến của bạn", .arrive, 0, ""),
        ("Rẽ phải vào Đường Trần Hưng Đạo, bên phải", .right, 0, "Trần Hưng Đạo"),
        ("Turn right onto Nguyen Hue Boulevard", .right, 0, "Nguyen Hue Boulevard"),
        ("Turn left on Le Loi", .left, 0, "Le Loi"),
        ("Take a slight right onto Highway 1", .slightRight, 0, "Highway 1"),
        ("Keep left to merge onto Vo Nguyen Giap toward Thu Duc", .keepLeft, 0, "Vo Nguyen Giap"),
        ("Make a U-turn at Truong Chinh", .uTurn, 0, ""),
        ("At the roundabout, take the second exit onto Pham Ngu Lao", .roundabout, 2, "Pham Ngu Lao"),
        ("At the roundabout, take the 3rd exit", .roundabout, 3, ""),
        ("At the roundabout, take exit 4 onto DT743", .roundabout, 4, "DT743"),
        ("Continue on Cach Mang Thang Tam", .straight, 0, "Cach Mang Thang Tam"),
        ("The destination is on your right", .arriveRight, 0, ""),
        ("Arrive at the destination", .arrive, 0, ""),
        ("", .unknown, 0, ""),
        // cau MapKit tieng Viet that ("Rẽ chếch về bên trái" chup tren may) va cac bien the
        ("Rẽ chếch về bên trái", .slightLeft, 0, ""),
        ("Rẽ chếch về bên phải vào Đường Láng Hạ", .slightRight, 0, "Láng Hạ"),
        ("Rẽ ngoặt sang trái vào Ngõ 120 Trường Chinh", .left, 0, "Ngõ 120 Trường Chinh"),
        ("Rẽ gấp về bên phải", .right, 0, ""),
        ("Ra khỏi vòng xuyến vào Đường số 1", .slightRight, 0, "Đường số 1"),
        ("Tại vòng xuyến, đi theo lối ra thứ tư vào Đường Láng Hoà Lạc", .roundabout, 4, "Láng Hoà Lạc"),
        ("Nhập làn vào Đại lộ Thăng Long", .ramp, 0, "ĐL Thăng Long"),
        ("Đi theo lối ra bên phải vào Cầu Nhật Tân", .keepRight, 0, "Cầu Nhật Tân"),
        ("Giữ làn bên trái để tiếp tục đi trên Đường Phạm Hùng", .keepLeft, 0, "Phạm Hùng"),
        ("Đi theo Đường trên cao Vành đai 3", .straight, 0, "Đường trên cao Vành đai 3"),
        ("Rẽ phải, sau đó rẽ trái vào Phố Vọng", .right, 0, ""),
        ("Quay đầu khi có thể", .uTurn, 0, ""),
        ("Chuẩn bị đỗ xe của bạn", .unknown, 0, ""),
        ("Prepare to park your car", .unknown, 0, ""),
        ("Proceed to the route", .straight, 0, ""),
        ("Merge onto I-280 N", .ramp, 0, "I-280 N"),
        ("Take the exit on the right onto QL1A", .keepRight, 0, "QL1A"),
        ("Điểm đến ở bên phải bạn", .arriveRight, 0, ""),
        ("Bạn đã đến nơi", .arrive, 0, "nơi"),
    ]
    for (t, k, n, st) in cases {
        let r = TurnText.parse(t)
        check(r.kind == k && r.exitNo == n && r.street == st, "\"\(t)\" -> \(r.kind) \(r.exitNo) \"\(r.street)\", can \(k) \(n) \"\(st)\"")
        // chu to hop roi (NFD) phai ra cung ket qua
        let d = TurnText.parse(t.decomposedStringWithCanonicalMapping)
        check(d == r, "NFD \"\(t)\"")
    }
    // muc do re theo goc do tren tuyen
    let R = TurnText.parse("Rẽ phải vào A"), S = TurnText.parse("Tiếp tục trên A"), U = TurnText.parse("")
    check(TurnText.classify(R, angle: 88) == .right && TurnText.classify(R, angle: 140) == .sharpRight && TurnText.classify(R, angle: 20) == .right, "goc re phai")
    check(TurnText.classify(R, angle: -30) == .right, "loi chi dan quyet dinh ben re")
    check(TurnText.classify(S, angle: 10) == nil && TurnText.classify(S, angle: -80) == .left, "di thang")
    check(TurnText.classify(U, angle: 5) == nil && TurnText.classify(U, angle: 40) == .slightRight && TurnText.classify(U, angle: -90) == .left && TurnText.classify(U, angle: -175) == .uTurn, "khong co chu")
}

// MARK: 1b. MapKit ghi loi chi dan cho CUOI moi buoc. Toa do lay tu vi du trong tai lieu Apple Maps Server API (GET /v1/directions, tuyen "4th St")
do {
    let paths: [[(Double, Double)]] = [
        [(37.7856, -122.401214)],
        [(37.7856, -122.401214), (37.785801, -122.401471), (37.785831, -122.401509)],
        [(37.785831, -122.401509), (37.786005, -122.401285), (37.786346, -122.400838), (37.78699, -122.400029), (37.78702, -122.39999)],
        [(37.78702, -122.39999), (37.786642, -122.399515), (37.786247, -122.399017), (37.786214, -122.398975)],
        [(37.786214, -122.398975), (37.785894, -122.399378), (37.785029, -122.40049), (37.78385, -122.401977), (37.783247, -122.402741)],
        [(37.783247, -122.402741), (37.782702, -122.402001), (37.782045, -122.401162), (37.780806, -122.399633), (37.780424, -122.399139)],
        [(37.780424, -122.399139), (37.780349, -122.39914), (37.780322, -122.399118), (37.779613, -122.398242), (37.779525, -122.398136)],
        [(37.779525, -122.398136), (37.779083, -122.397609), (37.777681, -122.395824), (37.776182, -122.393998), (37.775503, -122.393056)],
    ]
    let texts = ["", "Turn right onto Minna St", "Turn right onto New Montgomery St", "Turn right onto Howard St", "Turn left onto 4th St", "Keep right onto 4th St", "Keep right onto 4th St", "The destination is on your right"]
    let f = EnuFrame(lat: 37.7856, lon: -122.401214)
    var p: [Vec2] = [], ends: [Int] = []
    for s in paths { for (la, lo) in s { let q = Vec2(f.x(lo), f.y(la)); if let l = p.last, Poly.dist(l, q) < 0.5 { continue }; p.append(q) }; ends.append(p.count - 1) }
    let r = TurnText.place(points: p, ends: ends, texts: texts, lengths: [0, 37, 188, 127, 468, 446, 136, 633])
    check(r.atEnd == 4 && r.total == 4 && r.atStart < 4, "khop cuoi buoc \(r.atEnd)/\(r.total), dau buoc \(r.atStart)")
    let m = TurnText.maneuvers(points: p, steps: r.steps, destination: "Library")
    check(m.map { $0.type } == [.right, .right, .right, .left, .keepRight, .keepRight, .arriveRight], "\(m.map { $0.type })")
    check(m.map { $0.name } == ["Minna St", "New Montgomery St", "Howard St", "4th St", "4th St", "4th St", "Library"], "\(m.map { $0.name })")
    let n = Nav3Route(points: p, mans: m, totalM: 2033, timeS: 506)!
    // quang duong toi tung cho re = tong chieu dai cac buoc truoc do (so cua Apple)
    let want = [37.0, 225, 352, 820, 1266, 1402, 2035]
    for (k, w) in want.enumerated() { let s = n.s[n.mans[k].index]; check(abs(s - w) < 12, "cho re \(k) o \(s) m, Apple noi \(w)") }
    check(abs(m[0].angle - 88) < 15 && abs(m[3].angle + 90) < 15, "goc re \(m.map { $0.angle })")
    // neu mot ngay Apple doi sang ghi o dau buoc thi tu nhan ra
    let z = TurnText.place(points: p, ends: ends, texts: [""] + texts.dropLast(), lengths: [0, 37, 188, 127, 468, 446, 136, 633])
    check(z.atStart == 4 && z.steps[2].index == ends[1] && z.steps[2].text == texts[1], "tu nhan ra dau buoc: \(z.atEnd) \(z.atStart)")
}

// MARK: 1c. Vong xuyen: du dich vu dua diem VAO hay diem RA thi cung bao o cho vao, mui ten dung huong ra
do {
    for (exit, want) in [(75.0, 90.0), (180.0, 0.0), (270.0, -90.0)] {      // ra ben phai / di thang / ra ben trai (vong nguoc chieu kim dong ho)
        for r in [12.0, 20.0, 32.0] {
            var p = (0...10).map { Vec2(0, Double($0) * 20 - 200 - r) }                   // duong vao: tu nam len, toi mep duoi vong
            let entry = p.count - 1
            var a = 18.0
            while a <= exit { p.append(Vec2(r * sin(a * .pi / 180), -r * cos(a * .pi / 180))); a += 18 }
            let e = Vec2(r * sin(exit * .pi / 180), -r * cos(exit * .pi / 180)), out = p.count
            p.append(e)
            let h = exit == 180 ? 0.0 : (exit == 75 ? 90.0 : -90.0)
            for k in 1...8 { p.append(Vec2(e.x + sin(h * .pi / 180) * 22 * Double(k), e.y + cos(h * .pi / 180) * 22 * Double(k))) }
            for at in [entry, out] {
                let m = TurnText.maneuvers(points: p, steps: [TurnText.Step(index: at, text: "Tại vòng xuyến, đi theo lối ra thứ hai vào Đường Láng", length: 176)], destination: "Nhà")
                check(m[0].type == .roundabout && m[0].exitNo == 2, "loai")
                if at == entry || exit > 100 { check(abs(Poly.dist(p[m[0].index], p[entry])) < 14, "vong \(r) m, ra \(exit): bao o diem \(m[0].index), cho vao \(entry)") }
                check(abs(Poly.turn(Double(m[0].angle), want)) < (at == out && exit < 100 ? 60 : 26), "vong \(r) m, ra \(exit), diem \(at == entry ? "vao" : "ra"): goc \(m[0].angle), can \(want)")
            }
        }
    }
    // khuc cua gat truoc vong xuyen khong lam lui nham
    let q = [Vec2(-200, 0), Vec2(0, 0), Vec2(0, 60), Vec2(8, 66), Vec2(12, 78), Vec2(8, 90), Vec2(0, 96), Vec2(0, 200)]
    check(TurnText.roundaboutEntry(q, at: 2) == 2, "khuc cua truoc vong")
}

// MARK: 2. Tuyen + bam tuyen
do {
    let f = EnuFrame(lat: 10.7769, lon: 106.7009)
    check(abs(f.x(106.7109) - 1093.4) < 1.5 && abs(f.y(10.7869) - 1106.0) < 1.5, "he phang \(f.x(106.7109)) \(f.y(10.7869))")
    // hinh chu U: di len 500 m, sang phai 40 m, quay xuong 500 m (hai chieu cua cung mot duong lon)
    let p = [Vec2(0, 0), Vec2(0, 250), Vec2(0, 500), Vec2(20, 512), Vec2(40, 500), Vec2(40, 250), Vec2(40, 0)]
    let r = Nav3Route(points: p, mans: [Nav3Man(index: 3, type: .uTurn, name: "X"), Nav3Man(index: 6, type: .arrive, name: "Y")], totalM: 1050, timeS: 100)!
    check(r.mans.count == 2 && r.mans[1].index == r.x.count - 1 && abs(r.length - (500 + 2 * (400.0 + 144).squareRoot() + 500)) < 0.2, "do dai \(r.length)")
    // GPS o giua hai chieu, lech ve phia chieu kia: huong chay quyet dinh
    let up = r.match(x: 22, y: 200, course: 0, speed: 10, near: nil), down = r.match(x: 18, y: 200, course: 180, speed: 10, near: nil)
    check(abs(up.s - 200) < 2 && abs(down.s - (500 + 2 * (400.0 + 144).squareRoot() + 300)) < 2, "bam dung chieu \(up.s) \(down.s)")
    // dang o s = 200 thi khong nhay sang chieu ve du GPS troi
    let near = r.match(x: 25, y: 205, course: nil, speed: 0, near: 200)
    check(abs(near.s - 205) < 2, "khong nhay chieu \(near.s)")
    // lech tuyen: re nham o y = 250, di ngang ra ngoai
    var t = RouteTracker()
    var when = -1.0
    for i in 0..<25 { t.update(r, x: 0, y: Double(i) * 10, accuracy: 6, course: 0, speed: 10) }
    check(t.onRoute && !t.offRoute && abs((t.s ?? 0) - 240) < 2, "dang tren tuyen")
    for i in 1..<20 { t.update(r, x: -Double(i) * 10, y: 250, accuracy: 6, course: 270, speed: 10); if t.offRoute && when < 0 { when = Double(i) } }
    check(when > 0 && when <= 6, "bao lech sau \(when) giay")
    // mot lan GPS le loi 80 m: khong bao lech
    var g = RouteTracker()
    for i in 0..<10 { g.update(r, x: i == 5 ? 80 : 2, y: Double(i) * 10, accuracy: 8, course: 0, speed: 10); check(!g.offRoute, "bao lech oan") }
    // di nguoc chieu tuyen
    var w = RouteTracker()
    for i in 0..<8 { w.update(r, x: 0, y: 300 - Double(i) * 10, accuracy: 6, course: 180, speed: 10) }
    check(w.offRoute, "nguoc chieu")
    // tuyen rat dai: van gon trong gioi han va giu du cho re
    var rng = Rng(s: 7), q = [Vec2(0, 0)], h = 0.0
    var ms: [Nav3Man] = []
    for i in 1..<60_000 {
        h += (rng.u() - 0.5) * 0.3
        q.append(Vec2(q[i - 1].x + sin(h) * 9, q[i - 1].y + cos(h) * 9))
        if i % 300 == 0 { ms.append(Nav3Man(index: i, type: .left, name: "Đường số \(i)")) }
    }
    ms.append(Nav3Man(index: q.count - 1, type: .arrive, name: "Đích"))
    let t0 = Date()
    let big = Nav3Route(points: q, mans: ms, totalM: 540_000, timeS: 30_000)!
    check(big.blob.count <= 40_000 && big.mans.count == ms.count && big.mans.last!.index == big.x.count - 1, "tuyen dai: \(big.blob.count) B, \(big.mans.count) cho re")
    check(Nav3Wire.route(session: 1, id: 1, blob: big.blob, maxWrite: 182) != nil, "tuyen dai cat duoc goi")
    print(String(format: "tuyen 540 km: %d diem -> %d, %d B, %.0f ms", q.count, big.x.count, big.blob.count, Date().timeIntervalSince(t0) * 1000))
    check(Nav3Route(points: [Vec2(1, 1)], mans: [], totalM: 0, timeS: 0) == nil, "tuyen 1 diem")
    check(Nav3Route.utf8Prefix("Đường Nguyễn Thị Minh Khai nối dài qua khu dân cư số mười hai", 60).count <= 60, "cat ten")
    check(String(decoding: Nav3Route.utf8Prefix("e\u{302}\u{301}", 60), as: UTF8.self).unicodeScalars.count == 1, "ten phai dang dung san")
}

// MARK: 3. O ban do khu dan cu day dac
do {
    let f = EnuFrame(lat: 10.8, lon: 106.65)
    var rng = Rng(s: 21), feats: [TileShape] = []
    func add(_ c: UInt8, _ p: [Vec2]) { feats.append(TileShape(cls: c, lon: p.map { f.lon($0.x) }, lat: p.map { f.lat($0.y) })) }
    for i in 0..<60 {                                   // luoi hem ngoan ngoeo trong 1,5 x 1,5 km
        let c = -500 + Double(i) * 25
        var a: [Vec2] = [], b: [Vec2] = []
        for k in 0..<100 { let t = -500 + Double(k) * 15; a.append(Vec2(t, c + rng.u() * 5)); b.append(Vec2(c + rng.u() * 5, t)) }
        add(i % 12 == 0 ? 3 : (i % 4 == 0 ? 2 : (i % 2 == 0 ? 1 : 0)), a); add(i % 10 == 0 ? 2 : (i % 2 == 0 ? 1 : 0), b)
    }
    add(8, [Vec2(-600, -600), Vec2(1200, -600), Vec2(1200, 1200), Vec2(-600, 1200)])       // ca vung la nuoc
    let t0 = Date()
    let b = CellBuilder.build(CellID(x: 0, y: 0), features: feats, frame: f)!
    check(b.count <= 5200, "o day dac \(b.count) B")
    print(String(format: "o day dac nhat: %d B, dung trong %.0f ms", b.count, Date().timeIntervalSince(t0) * 1000))
    check(CellBuilder.build(CellID(x: 40, y: 40), features: feats, frame: f) == nil, "o trong")
    let wr = Nav3Wire.tile(session: 1, slot: 63, gen: 9, blob: b, maxWrite: 182)!
    check(wr.allSatisfy { $0.count <= 182 } && wr.map { $0.count - 6 }.reduce(0, +) == b.count, "cat goi")
}

// MARK: 4. Dieu phoi gui: vi tri luon di truoc, phien moi, tuyen thay giua chung
do {
    let l = Nav3Link()
    check(l.pull(now: 0, maxWrite: 182) == nil, "chua dan duong")
    let fr = EnuFrame(lat: 10, lon: 106)
    let r = Nav3Route(points: (0..<200).map { Vec2(Double($0) * 7, ($0 % 2 == 0) ? 0 : 30) }, mans: [Nav3Man(index: 199, type: .arrive)], totalM: 1, timeS: 1)!
    let blob = [UInt8](repeating: 1, count: 900)
    l.cellProvider = { $0.x == 0 ? .ready(blob, version: 1) : .empty }
    l.start(origin: fr)
    l.setRoute(r)
    l.setWanted([CellID(x: 0, y: 0), CellID(x: 1, y: 0), CellID(x: 0, y: 1)])
    let s = l.pull(now: 0, maxWrite: 182)!
    check(s[0] == 0x20 && s.count == 10 && l.pull(now: 0.1, maxWrite: 182) == nil && l.pull(now: 1, maxWrite: 182)?[0] == 0x20, "mo phien, cho tra loi, thu lai")
    l.onAck(kind: 4, id: s[1], status: 0, detail: 0, now: 1)
    check(l.pull(now: 1, maxWrite: 182) == nil, "chua cap luot thi khong gui ban do")
    var fx = Nav3Fix(); fx.flags = 7; fx.routeId = l.currentRouteId; fx.validAt = 0.5
    l.setFix(fx)
    let p = l.pull(now: 1.5, maxWrite: 182)!
    check(p[0] == 0x24 && p.count == 25 && p[3] & 1 == 0 && Int(p[5]) | Int(p[6]) << 8 == 1250, "vi tri khi board chua co tuyen: khong bam tuyen, tuoi dung")
    l.grant(60)
    var seen: [UInt8] = []
    while let q = l.pull(now: 2, maxWrite: 182) { seen.append(q[0]); if seen.count == 2 { l.setFix(fx) } }
    let fixAt = seen.firstIndex(of: 0x24)
    check(fixAt == 2, "vi tri chen ngang giua luc gui tuyen (\(fixAt ?? -1))")
    check(seen.filter { $0 == 0x21 }.count == (r.blob.count + 176) / 177 && seen.filter { $0 == 0x22 }.count == 2 * ((900 + 175) / 176), "du goi tuyen + 2 o, o trong khong gui: \(seen.count)")
    l.onAck(kind: 1, id: l.currentRouteId, status: 1, detail: 0, now: 2)
    l.setFix(fx)
    check(l.pull(now: 2.1, maxWrite: 182)![3] & 1 == 1 && l.routeReady, "co tuyen roi thi bam tuyen")
    l.onAck(kind: 2, id: 0, status: 1, detail: 1, now: 2.2)
    l.grant(60)
    check(l.pull(now: 3, maxWrite: 182) == nil, "o thu hai con cho xac nhan")
    check(l.pull(now: 6.5, maxWrite: 182)?[0] == 0x22, "qua 4 giay khong xac nhan thi gui lai")
    l.onAck(kind: 3, id: 9, status: 0, detail: 0, now: 7)
    check(l.pull(now: 7, maxWrite: 182)?[0] == 0x20 && l.ackedRouteId == 0, "board khoi dong lai: mo phien lai")
    l.stop()
    check(l.pull(now: 8, maxWrite: 182) == nil && !l.active, "dung")
}

// MARK: 5. Chon o quanh xe
do {
    let p = (0..<300).map { Vec2(100 + Double($0) * 50, 100 + sin(Double($0) / 9) * 300) }
    let r = Nav3Route(points: p, mans: [], totalM: 15_000, timeS: 900)!
    let c = Nav3Link.cells(around: p[0], route: r, s: 0)
    check(c.count > 30 && c.count <= Nav3Wire.slots && Set(c).count == c.count && c[0] == CellID.containing(p[0]), "\(c.count) o, dau tien \(c[0])")
    let far = c.last!                                  // o xa nhat van la o doc tuyen phia truoc, khong phai phia sau
    check(far.x > 10, "o xa nhat \(far)")
    // thanh pho cheo goc: khong vuot qua so ngan nho tren board
    let z = Nav3Route(points: (0..<400).map { Vec2(Double($0) * 40, Double($0) * 40) }, mans: [], totalM: 22_000, timeS: 900)!
    check(Nav3Link.cells(around: Vec2(0, 0), route: z, s: 0, ahead: 40_000).count == Nav3Wire.slots, "cat dung 64 o")
    let near = Set(c.prefix(12))
    check(near.contains(CellID(x: 0, y: 0)) && near.contains(CellID(x: 0, y: -1)) && near.contains(CellID(x: -1, y: 0)), "o quanh xe truoc")
}

// MARK: 6. Bo nao dan duong: noi tu xe toi tuyen, quay dau, bo lo cho re, GPS troi luc dung yen, toi noi
do {
    let f = EnuFrame(lat: 10.7769, lon: 106.7009)
    func input(_ p: [Vec2], _ st: [TurnText.Step]) -> Nav3RouteInput { Nav3RouteInput(lat: p.map { f.lat($0.y) }, lon: p.map { f.lon($0.x) }, steps: st, destination: "Nhà", totalM: 900, timeS: 90) }
    func gps(_ x: Double, _ y: Double, _ v: Double, _ c: Double, _ t: Double) -> GpsSample { GpsSample(lat: f.lat(y), lon: f.lon(x), speed: v, course: c, accuracy: 6, time: t) }
    var line = (0...20).map { Vec2(Double($0) * 25, 0) }
    line += (1...16).map { Vec2(500, Double($0) * 25) }
    let steps = [TurnText.Step(index: 0, text: "", length: 500), TurnText.Step(index: 20, text: "Rẽ trái vào Lê Lợi", length: 400), TurnText.Step(index: 36, text: "Điểm đến ở bên phải bạn", length: 0)]
    func fresh() -> Nav3Driver { let d = Nav3Driver(); d.begin(lat: f.lat0, lon: f.lon0); return d }

    // 1) dang o trong san, cach dau tuyen 40 m: co doan noi, khong bao re gia, cho re that dung quang duong
    var d = fresh()
    check(d.setRoute(input(line, steps), here: gps(-20, 35, 0, -1, 0), now: 0), "dat tuyen")
    check(d.route!.mans.map { $0.type } == [.left, .arriveRight] && abs(d.route!.s[d.route!.mans[0].index] - 540.3) < 1, "doan noi san nha \(d.route!.mans) \(d.route!.s)")
    check(d.tracker.onRoute, "trong san van bam doan noi")
    // chua biet vi tri luc bam bat dau: lan GPS dau tien tu noi
    d = fresh(); d.setRoute(input(line, steps), here: nil, now: 0)
    let id0 = d.link.currentRouteId
    d.fix(gps(-20, 35, 0, -1, 1), now: 1)
    check(d.link.currentRouteId != id0 && abs(d.route!.length - 940.3) < 1, "noi o lan GPS dau")
    // dang o ngay tren tuyen: khong noi, khong gui lai tuyen
    d = fresh(); d.setRoute(input(line, steps), here: nil, now: 0); let id1 = d.link.currentRouteId
    d.fix(gps(3, 2, 0, -1, 1), now: 1); check(d.link.currentRouteId == id1, "khong can noi")

    // 2) dang chay ve phia tay, tuyen di ve phia dong: bao quay dau o phia truoc
    d = fresh(); d.setRoute(input(line, steps), here: gps(-30, 0, 9, 270, 0), now: 0)
    let u = d.route!.mans[0]
    check(u.type == .uTurn && d.route!.s[u.index] >= 34 && d.route!.s[u.index] < 40, "quay dau \(u) \(d.route!.s[u.index])")
    check(d.route!.mans.map { $0.type } == [.uTurn, .left, .arriveRight], "sau quay dau van du cho re")
    // tuyen bat dau o phia truoc xe 40 m nhung di nguoc lai: quay dau ngay tai do
    d = fresh(); d.setRoute(input(line, steps), here: gps(40, 1, 9, 270, 0), now: 0)
    check(d.route!.mans[0].type == .uTurn && abs(d.route!.s[d.route!.mans[0].index] - 40) < 1.5, "quay dau tai dau tuyen \(d.route!.s[d.route!.mans[0].index])")

    // 3) bo lo cho re: hoi duong moi mot lan, roi gian dan
    d = fresh(); d.setRoute(input(line, steps), here: gps(0, 0, 0, -1, 0), now: 0)
    var t = 0.0, x = 0.0, asked: [Double] = []
    while x < 500 { t += 1; x += 11; d.fix(gps(x, 1, 11, 90, t), now: t); check(!d.needsReroute(now: t), "hoi duong oan o \(x)") }
    while x < 1700 { t += 1; x += 11; d.fix(gps(x, 1, 11, 90, t), now: t); if d.needsReroute(now: t) { asked.append(x); d.rerouteStarted(now: t); check(d.rerouting, "co dang tim"); d.rerouteEnded() } }
    check(asked.first ?? 999 < 545 && asked.count >= 3 && asked.count <= 6, "cac lan hoi duong o \(asked)")
    let o = Nav3Driver.rerouteOrigin(gps(600, 1, 11, 90, 0)); check(abs(f.x(o.lon) - 632.4) < 1 && abs(f.y(o.lat) - 1) < 1, "hoi tu phia truoc xe")

    // 4) dung yen trong nha cao tang, GPS nhay 60 m: khong hoi duong
    d = fresh(); d.setRoute(input(line, steps), here: gps(100, 0, 0, -1, 0), now: 0)
    for i in 1..<40 { d.fix(gps(100 + (i % 5 == 0 ? 60 : 0), Double(i % 3) * 35, 0.3, -1, Double(i)), now: Double(i)); check(!d.needsReroute(now: Double(i)), "dung yen ma hoi duong") }

    // 5) toi noi: bao mot lan, sau do khong hoi duong nua du xe chay tiep
    d = fresh(); d.setRoute(input(line, steps), here: gps(500, 200, 8, 0, 0), now: 0)
    t = 0; var y = 200.0
    while y < 700 { t += 1; y += 8; d.fix(gps(501, y, 8, 0, t), now: t); check(!d.needsReroute(now: t), "da toi noi ma con hoi duong") }
    check(d.arrivedAt != nil, "phai bao toi noi")

    // 6) mat GPS: board duoc bao, vi tri giu nguyen
    d = fresh(); d.link.onLog = { _ in }; d.setRoute(input(line, steps), here: gps(100, 0, 9, 90, 0), now: 0)
    var last: [UInt8] = []
    func drain(_ n: Double) { while let p = d.link.pull(now: n, maxWrite: 182) { if p[0] == 0x20 { d.link.onAck(kind: 4, id: p[1], status: 0, detail: 0, now: n) }; if p[0] == 0x24 { last = p } } }
    drain(0.1); d.tick(now: 2); drain(2); check(last[3] & 0x10 == 0, "moi 2 giay chua coi la mat GPS")
    d.tick(now: 5); drain(5); check(last[3] & 0x10 != 0, "mat GPS sau 5 giay"); d.fix(gps(150, 0, 9, 90, 6), now: 6); drain(6); check(last[3] & 0x10 == 0, "co lai GPS")
}

// MARK: 7. Dich vu du phong Valhalla: doc ket qua JSON, vong xuyen, ten duong, yeu cau co huong xe
do {
    func enc(_ v: Int) -> String { var u = v < 0 ? ~(v << 1) : v << 1, o = ""; while u >= 32 { o.unicodeScalars.append(UnicodeScalar(UInt8((32 | (u & 31)) + 63))); u >>= 5 }; o.unicodeScalars.append(UnicodeScalar(UInt8(u + 63))); return o }
    let f = EnuFrame(lat: 21.03, lon: 105.85)
    // len bac 300 m, vong xuyen ban kinh 15 m (di nua vong), len bac tiep 200 m, re phai 100 m
    var p = [Vec2(0, 0), Vec2(0, 150), Vec2(0, 285)]
    for a in stride(from: 15.0, through: 180, by: 15) { p.append(Vec2(15 * sin(a * .pi / 180), 300 - 15 * cos(a * .pi / 180))) }
    p += [Vec2(0, 420), Vec2(0, 520), Vec2(60, 520), Vec2(100, 520)]
    var sh = "", pa = 0, po = 0
    for q in p { let a = Int((f.lat(q.y) * 1e6).rounded()), o = Int((f.lon(q.x) * 1e6).rounded()); sh += enc(a - pa) + enc(o - po); pa = a; po = o }
    let m: [[String: Any]] = [
        ["type": 1, "begin_shape_index": 0, "street_names": ["Đường Láng"], "length": 0.285],
        ["type": 26, "begin_shape_index": 2, "length": 0.047, "roundabout_exit_count": 2],
        ["type": 27, "begin_shape_index": 14, "street_names": ["Đường Trần Duy Hưng"], "length": 0.205],
        ["type": 10, "begin_shape_index": 16, "street_names": ["Phố Trung Kính"], "length": 0.1],
        ["type": 6, "begin_shape_index": 18, "length": 0],
    ]
    let j = try! JSONSerialization.data(withJSONObject: ["trip": ["legs": [["shape": sh, "maneuvers": m]], "summary": ["time": 77.5, "length": 0.63]]])
    let r = Valhalla.parse(j, destination: "Nhà")!
    check(r.lat.count == p.count && abs(f.x(r.lon.last!) - 100) < 0.2 && abs(f.y(r.lat.last!) - 520) < 0.2, "hinh dang")
    check(r.mans.map { $0.type } == [NavTurn.none, .roundabout, NavTurn.none, .right, .arriveLeft], "\(r.mans.map { $0.type })")
    check(r.mans.map { $0.name } == ["Láng", "Trần Duy Hưng", "Trần Duy Hưng", "Trung Kính", "Nhà"], "\(r.mans.map { $0.name })")
    check(r.mans[1].exitNo == 2 && abs(r.mans[1].angle) < 12 && abs(r.mans[3].angle - 90) < 6 && r.timeS == 77.5, "goc \(r.mans.map { $0.angle })")
    let d = Nav3Driver(); d.begin(lat: f.lat0, lon: f.lon0)
    check(d.setRoute(r, here: GpsSample(lat: f.lat(-30), lon: f.lon(0), speed: 0, course: -1, accuracy: 5, time: 0), now: 0) && abs(d.route!.s[d.route!.mans[1].index] - 315) < 1, "noi vao bo dan duong \(d.route!.mans)")
    check(Valhalla.parse(Data("{}".utf8), destination: "") == nil && Valhalla.parse(Data("<html>".utf8), destination: "") == nil && Valhalla.parse(j.prefix(200), destination: "") == nil, "du lieu hong")
    var rng = Rng(s: 5); let raw = [UInt8](j)
    for _ in 0..<3000 { var b = raw; for _ in 0..<3 { b[Int(rng.u() * Double(b.count))] = UInt8(32 + rng.u() * 90) }; if let z = Valhalla.parse(Data(b), destination: "x") { check(z.mans.allSatisfy { $0.index >= 0 && $0.index < z.lat.count }, "chi so ngoai tuyen"); let e = Nav3Driver(); e.begin(lat: 21, lon: 105); e.setRoute(z, here: nil, now: 0) } }
    func obj(_ d: Data?) -> [String: Any] { (try! JSONSerialization.jsonObject(with: d!)) as! [String: Any] }
    let q = obj(Valhalla.body(from: (21, 105), heading: 359.7, to: (21.1, 105.1), vehicle: .car, avoidHighway: true, avoidToll: false, english: false))
    let l0 = (q["locations"] as! [[String: Any]])[0]
    check((l0["heading"] as! NSNumber).intValue == 0 && ((q["costing_options"] as! [String: [String: Any]])["auto"]!["use_highways"] as! NSNumber).doubleValue == 0 && q["exclude_locations"] == nil, "yeu cau o to")
    // Xe may: kieu tinh motorcycle, KHONG phat quoc lo (use_highways), diem can tranh duoc gui kem
    let k = obj(Valhalla.body(from: (21, 105), heading: nil, to: (21.1, 105.1), vehicle: .bike, avoidHighway: true, avoidToll: true, exclude: [(21.05, 105.05)], english: false))
    let ko = (k["costing_options"] as! [String: [String: Any]])["motorcycle"]!
    check(k["costing"] as? String == "motorcycle" && ko["use_highways"] == nil && (ko["use_tolls"] as! NSNumber).doubleValue == 0 && (ko["top_speed"] as! NSNumber).intValue == 70, "yeu cau xe may \(k)")
    check(((k["exclude_locations"] as! [[String: Any]])[0]["lat"] as! NSNumber).doubleValue == 21.05 && (k["locations"] as! [[String: Any]])[0]["heading"] == nil, "diem can tranh")
}

// MARK: 8. Duong cho xe may: ten duong, bien chi huong, duong dan re gat, cao toc phai tranh, loi may chu
func syncWait(_ f: @escaping () async -> Void) { let g = DispatchSemaphore(value: 0); Task.detached { await f(); g.signal() }; g.wait() }
do {
    func enc(_ v: Int) -> String { var u = v < 0 ? ~(v << 1) : v << 1, o = ""; while u >= 32 { o.unicodeScalars.append(UnicodeScalar(UInt8((32 | (u & 31)) + 63))); u >>= 5 }; o.unicodeScalars.append(UnicodeScalar(UInt8(u + 63))); return o }
    let f = EnuFrame(lat: 21.0, lon: 105.82)
    func shape(_ p: [Vec2]) -> String { var sh = "", pa = 0, po = 0; for q in p { let a = Int((f.lat(q.y) * 1e6).rounded()), o = Int((f.lon(q.x) * 1e6).rounded()); sh += enc(a - pa) + enc(o - po); pa = a; po = o }; return sh }
    func reply(_ p: [Vec2], _ m: [[String: Any]], highway: Bool = false) -> Data { try! JSONSerialization.data(withJSONObject: ["trip": ["legs": [["shape": shape(p), "maneuvers": m]], "summary": ["time": 100, "has_highway": highway]]]) }
    // len bac 200, duong dan ben phai re gat 90 do, 300 m dong, duong dan tach nhe ben phai, thang tiep
    let p = [Vec2(0, 0), Vec2(0, 100), Vec2(0, 200), Vec2(60, 200), Vec2(300, 200), Vec2(340, 188), Vec2(420, 160), Vec2(700, 160)]
    let text: ([String]) -> [[String: Any]] = { $0.map { ["text": $0] } }
    let m: [[String: Any]] = [
        ["type": 1, "begin_shape_index": 0, "street_names": ["QL.32", "Đường Hồ Tùng Mậu"], "length": 0.2],
        ["type": 18, "begin_shape_index": 2, "length": 0.3, "sign": ["exit_toward_elements": text(["Cầu Vĩnh Tuy", "Ngã Tư Vọng"])]],
        ["type": 20, "begin_shape_index": 4, "length": 0.12, "street_names": ["ĐT.406"], "begin_street_names": ["Đường Võ Nguyên Giáp"]],
        ["type": 8, "begin_shape_index": 6, "length": 0.28, "street_names": ["CT.01", "AH1"]],
        ["type": 4, "begin_shape_index": 7, "length": 0],
    ]
    let r = Valhalla.answer(reply(p, m), destination: "Nhà", english: false)!
    check(r.route.mans.map { $0.type } == [NavTurn.none, .right, .keepRight, NavTurn.none, .arrive], "loai \(r.route.mans.map { $0.type })")
    check(r.route.mans.map { $0.name } == ["Hồ Tùng Mậu", "hướng Cầu Vĩnh Tuy", "Võ Nguyên Giáp", "CT.01", "Nhà"], "ten \(r.route.mans.map { $0.name })")
    check(r.motorwayM == 0 && r.motorway.isEmpty, "khong co cao toc")
    check(Valhalla.answer(reply(p, m), destination: "", english: true)!.route.mans[1].name == "Cầu Vĩnh Tuy", "bien chi huong tieng Anh")
    check(Valhalla.turn(18, near: 20) == .keepRight && Valhalla.turn(19, near: -90) == .left && Valhalla.turn(19, near: 90) == .keepLeft && Valhalla.turn(17, near: 3) == nil && Valhalla.turn(17, near: 80) == .right && Valhalla.turn(27, near: 90) == nil && Valhalla.turn(4, near: 0) == nil, "duong dan")

    // Loi "rẽ" phai khop voi cam giac cua nguoi lai
    func first(_ q: [Vec2], type: Int, at: Int, next: Int? = nil, before: Double, after: Double) -> NavTurn? {
        var ms: [[String: Any]] = [["type": 1, "begin_shape_index": 0], ["type": type, "begin_shape_index": at, "bearing_before": before, "bearing_after": after, "street_names": ["Đường X"]]]
        if let n = next { ms.append(["type": 10, "begin_shape_index": n]) }
        ms.append(["type": 4, "begin_shape_index": q.count - 1])
        return Valhalla.answer(reply(q, ms), destination: "", english: false)!.route.mans.first { $0.name == "X" }?.type
    }
    // Mai Dich that: huong vao 108, vao doan noi 10 m lech trai (50), roi lai chay 100 -> "giữ trái", khong phai "rẽ trái"
    func go(_ a: Vec2, _ deg: Double, _ d: Double) -> Vec2 { Vec2(a.x + sin(deg * .pi / 180) * d, a.y + cos(deg * .pi / 180) * d) }
    let j0 = Vec2(0, 0), j1 = go(j0, 108, 300), j2 = go(j1, 50, 10), j3 = go(j2, 100, 500)
    check(first([j0, j1, j2, j3], type: 15, at: 1, before: 108, after: 50) == .keepLeft, "lach sang duong song song")
    // ... con neu sau do duong lech han 32 do sang trai -> "chếch trái"
    let j4 = go(go(j2, 100, 22), 76, 400)
    check(first([j0, j1, j2, go(j2, 100, 22), j4], type: 15, at: 1, before: 108, after: 50) == .slightLeft, "lech dan sang trai")
    // Len cau thang phia truoc ma may chu goi la "bear right": "giữ phải"; chech 35 do that thi van la chech
    check(first([Vec2(0, 0), Vec2(0, 300), Vec2(3, 330), Vec2(3, 800)], type: 9, at: 1, before: 0, after: 6) == .keepRight, "chech rat it")
    check(first([Vec2(0, 0), Vec2(0, 300), go(Vec2(0, 300), 35, 400)], type: 9, at: 1, before: 0, after: 35) == .slightRight, "chech that")
    // Nga tu rong: 35 m dau con di thang roi moi re trai 90 -> van la "rẽ trái"
    check(first([Vec2(0, 0), Vec2(0, 300), Vec2(0, 335), Vec2(-400, 335)], type: 15, at: 1, before: 0, after: 0) == .left, "nga tu rong")
    check(first([Vec2(0, 0), Vec2(0, 300), Vec2(400, 300)], type: 10, at: 1, before: 0, after: 90) == .right, "nga tu thuong")
    // Hai nga re sat nhau (trai roi phai sau 14 m): giu nguyen loi may chu
    check(first([Vec2(0, 0), Vec2(0, 300), Vec2(-14, 300), Vec2(-14, 700)], type: 15, at: 1, next: 2, before: 0, after: 270) == .left, "trai roi phai ngay")
    // Duong dan: re phai 90 do o nga tu rong = "rẽ phải"; tach nhe roi cong dan = "giữ phải"
    check(first([Vec2(0, 0), Vec2(0, 300), Vec2(0, 330), Vec2(400, 330)], type: 18, at: 1, before: 0, after: 80) == .right, "duong dan re gat")
    check(first([Vec2(0, 0), Vec2(0, 300), Vec2(12, 360), Vec2(40, 430), Vec2(120, 520)], type: 20, at: 1, before: 0, after: 11) == .keepRight, "loi ra tach nhe")
    check(Valhalla.turn(9, near: 70) == .right && Valhalla.turn(9, near: 30) == .slightRight && Valhalla.turn(16, near: -75) == .left, "chech ma cong nhieu")

    // Tuyen co 2400 m cao toc o giua
    let hp = [Vec2(0, 0), Vec2(0, 300), Vec2(0, 1500), Vec2(0, 2700), Vec2(200, 2700)]
    func hw(_ on: Bool) -> [[String: Any]] { [["type": 1, "begin_shape_index": 0, "length": 0.3], ["type": 17, "begin_shape_index": 1, "length": 2.4, "street_names": ["CT.37"]].merging(on ? ["highway": true] : [:]) { a, _ in a }, ["type": 10, "begin_shape_index": 3, "length": 0.2], ["type": 4, "begin_shape_index": 4, "length": 0]] }
    let dirty = reply(hp, hw(true), highway: true), clean = reply([Vec2(0, 0), Vec2(-300, 0), Vec2(-300, 2700), Vec2(200, 2700)], [["type": 1, "begin_shape_index": 0], ["type": 10, "begin_shape_index": 1], ["type": 10, "begin_shape_index": 2], ["type": 4, "begin_shape_index": 3]])
    let d = Valhalla.answer(dirty, destination: "", english: false)!
    check(abs(d.motorwayM - 2400) < 2 && d.motorway.count == 4 && d.motorway.allSatisfy { abs(f.x($0.lon)) < 0.3 && f.y($0.lat) > 600 && f.y($0.lat) < 2400 }, "cao toc \(d.motorwayM) \(d.motorway.map { f.y($0.lat) })")
    check(Valhalla.answer(reply(hp, hw(false), highway: true), destination: "", english: false)!.motorwayM == 1, "may chu noi co cao toc nhung khong chi doan nao")

    var asked: [[String: Any]] = []
    func run(_ replies: [Data?], timeout: Double = 12) -> Valhalla.Reply {
        asked = []
        Valhalla.testFetch = { q in let i = asked.count; asked.append((try! JSONSerialization.jsonObject(with: q)) as! [String: Any]); return i < replies.count ? replies[i] : replies.last! }
        var out = Valhalla.Reply.noPath
        syncWait { out = await Valhalla.bikeRoute(from: (21, 105.82), heading: 10, to: (21.02, 105.82), destination: "Nhà", avoidToll: false, english: false, timeout: timeout) }
        Valhalla.testFetch = nil
        return out
    }
    func fault(_ code: Int) -> Data { Data("{\"error_code\":\(code),\"error\":\"x\",\"status_code\":400}".utf8) }
    if case .ok(let a) = run([clean]) { check(a.motorwayM == 0 && asked.count == 1, "sach ngay lan dau") } else { check(false, "phai co duong") }
    if case .ok(let a) = run([dirty, clean]) {          // dinh cao toc: hoi lai, gui kem diem can tranh
        check(a.motorwayM == 0 && asked.count == 2 && asked[0]["exclude_locations"] == nil && (asked[1]["exclude_locations"] as? [Any])?.count == 4, "hoi lai de tranh cao toc \(asked.count)")
    } else { check(false, "phai co duong") }
    if case .ok(let a) = run([dirty]) { check(a.motorwayM > 2000 && asked.count == 3, "khong tranh duoc: dung + bao, hoi \(asked.count) lan") } else { check(false, "phai co duong") }
    if case .ok(let a) = run([dirty, fault(442)]) { check(a.motorwayM > 2000 && asked.count == 2, "tranh them thi het duong") } else { check(false, "phai co duong") }
    if case .ok(let a) = run([dirty, nil]) { check(a.motorwayM > 2000, "mat mang luc hoi lai") } else { check(false, "phai co duong") }
    if case .ok = run([dirty, clean], timeout: 1.2) { check(asked.count == 1, "het gio thi khong hoi them") } else { check(false, "phai co duong") }
    if case .noPath = run([fault(442)]) {} else { check(false, "442 = khong co duong") }
    if case .noPath = run([fault(171)]) {} else { check(false, "171 = khong co duong gan do") }
    if case .failed = run([fault(154)]) {} else { check(false, "loi khac: hoi lai sau") }
    if case .failed = run([nil]) {} else { check(false, "mat mang") }
    if case .failed = run([Data("<html>429".utf8)]) {} else { check(false, "rac") }
    if case .failed = Valhalla.read(status: 502, Data("bad gateway".utf8), destination: "", english: false) {} else { check(false, "HTTP 502") }
    var many: [[String: Any]] = []; for i in 0..<12 { many.append(["type": 17, "begin_shape_index": i, "length": 6, "highway": true]) }
    let long = (0..<13).map { Vec2(0, Double($0) * 6000) }
    if case .ok = run([reply(long, many)]) { check(((asked[1]["exclude_locations"] as? [Any])?.count ?? 99) <= 45, "may chu chi nhan 50 diem") } else { check(false, "phai co duong") }
}

// ---------------------------------------------------------------- VIETMAP
do {
    let f = EnuFrame(lat: 21, lon: 105.8)
    func e(_ v: Int) -> String { var u = v < 0 ? ~(v << 1) : v << 1, o = ""; while u >= 32 { o.unicodeScalars.append(UnicodeScalar(UInt8((32 | (u & 31)) + 63))); u >>= 5 }; o.unicodeScalars.append(UnicodeScalar(UInt8(u + 63))); return o }
    func poly(_ p: [Vec2]) -> String { var s = "", a = 0, b = 0; for q in p { let x = Int((f.lat(q.y) * 1e5).rounded()), y = Int((f.lon(q.x) * 1e5).rounded()); s += e(x - a) + e(y - b); a = x; b = y }; return s }
    func step(_ sign: Int, _ at: Int, _ to: Int, _ name: String, _ text: String = "", _ d: Double = 100) -> [String: Any] { ["distance": d, "heading": 0, "sign": sign, "interval": [at, to], "text": text, "time": 1000, "street_name": name] }
    func body(_ p: [Vec2], _ ins: [[String: Any]], code: String = "OK") -> Data {
        try! JSONSerialization.data(withJSONObject: ["license": "vietmap", "code": code, "paths": [["distance": 1, "time": 351400, "points_encoded": true, "points": poly(p), "instructions": ins]]] as [String: Any])
    }
    // Thang 300 m, re phai 400 m, re trai gap khuc, vong xuyen, toi dich. Co mot diem trung nhau o giua de thu doi chi so.
    let p = [Vec2(0, 0), Vec2(0, 150), Vec2(0, 150), Vec2(0, 300), Vec2(400, 300), Vec2(400, 700), Vec2(430, 720), Vec2(830, 720)]
    let ok = body(p, [step(0, 0, 3, "Đường Một", "Tiếp tục"), step(2, 3, 4, "Đường Hai", "Rẽ phải"), step(-2, 4, 5, "Đường Ba", "Rẽ trái"),
                      step(6, 5, 7, "Đường Bốn", "Tại vòng xuyến, đi theo lối ra thứ 2 vào Đường Bốn"), step(4, 7, 7, "", "Đến nơi")])
    if case .success(let r) = VietMap.read(ok, destination: "Nhà") {
        let m = r.mans.filter { $0.type != .none }
        check(r.lat.count == 7 && abs(r.lat[0] - 21) < 2e-5 && abs(r.lon[0] - 105.8) < 2e-5, "5 so le, bo diem trung: \(r.lat.count) \(r.lat[0])")
        check(abs(r.totalM - 1536) < 6 && abs(r.timeS - 351.4) < 0.01, "dai \(r.totalM) giay \(r.timeS)")
        check(m.map { $0.type } == [.right, .left, .roundabout, .arrive], "cho re \(m.map { $0.type })")
        check(m.map { $0.index } == [2, 3, 4, 6] && m[0].name == TurnText.tidy("Đường Hai") && m[2].exitNo == 2 && m[3].name == "Nhà", "vi tri / ten \(m.map { $0.index })")
        check(r.mans.first?.type == NavTurn.none && r.mans.first?.name == TurnText.tidy("Đường Một"), "ten duong dau tien")
    } else { check(false, "phai doc duoc") }
    for (s, want) in [(-98, NavTurn.uTurn), (-8, .uTurn), (8, .uTurnRight), (-3, .sharpLeft), (3, .sharpRight)] { check(Valhalla.turn(VietMap.valhallaType(s), near: 0) == want, "ma \(s)") }
    check(Valhalla.turn(VietMap.valhallaType(77), near: 0) == nil && Valhalla.turn(VietMap.valhallaType(77), near: -90) == .left, "ma la: theo hinh dang duong")
    check(VietMap.exitNumber("Đi theo lối ra thứ 3") == 3 && VietMap.exitNumber("Rẽ phải vào đường 30") == 0, "loi ra")
    func fail(_ d: Data) -> VietMap.Failure? { if case .failure(let x) = VietMap.read(d, destination: "") { return x }; return nil }
    check(fail(body(p, [], code: "ZERO_RESULTS")) == .noPath && fail(body(p, [], code: "OVER_DAILY_LIMIT")) == .quota && fail(body(p, [], code: "INVALID_REQUEST")) == .server(200), "ma loi")
    check(fail(Data("Your request is limited".utf8)) == .unreadable && fail(Data("{}".utf8)) == .noPath && fail(body([Vec2(0, 0)], [step(0, 0, 0, "")])) == .unreadable, "rac")
    _ = VietMap.read(body(p, [step(2, 99, 120, "x"), step(2, -4, 1, "y")]), destination: "")          // chi so ngoai tuyen: khong sap

    var urls: [String] = []
    func with<T>(_ code: Int, _ d: Data?, _ job: @escaping () async -> T) -> T {
        VietMap.testFetch = { u in urls.append(u.absoluteString); return (code, d) }
        var out: T!
        syncWait { out = await job() }
        VietMap.testFetch = nil
        return out
    }
    let list = Data("[{\"ref_id\":\"auto:AB+/=c\",\"distance\":1.25,\"address\":\"Phường Chợ Quán\",\"name\":\"197 Trần Phú\",\"display\":\"197 Trần Phú, Phường Chợ Quán\"},{\"name\":\"khong co ref\"},{\"ref_id\":\"auto:2\",\"name\":\"\",\"display\":\"Hồ Gươm\",\"address\":null,\"distance\":null}]".utf8)
    let found = with(200, list) { await VietMap.search("phở & bún + 1", near: (21.0285, 105.8522), access: .key("K1")) }
    if case .success(let h) = found { check(h.count == 2 && h[0].km == 1.25 && h[1].name == "Hồ Gươm" && h[1].km == nil, "ket qua \(h)") } else { check(false, "tim") }
    check(urls[0].hasPrefix("https://maps.vietmap.vn/api/autocomplete/v4?text=ph%E1%BB%9F%20%26%20b%C3%BAn%20%2B%201&") && urls[0].contains("focus=21.028500,105.852200") && urls[0].hasSuffix("apikey=K1"), urls[0])
    let hit = VietMap.Hit(ref: "auto:AB+/=c", name: "197 Trần Phú", address: "", km: nil)
    if case .success(let q) = with(200, Data("{\"display\":\"x\",\"lat\":10.759222947000069,\"lng\":106.67590269100003}".utf8), { await VietMap.place(hit, access: .key("K1")) }) { check(abs(q.lat - 10.7592229) < 1e-6 && q.name == "197 Trần Phú", "toa do") } else { check(false, "place") }
    check(urls[1].contains("refid=auto%3AAB%2B%2F%3Dc&"), urls[1])
    _ = with(200, ok) { await VietMap.route(from: (21, 105.8), heading: -10, to: (21.02, 105.82), destination: "", access: .key("K1"), timeout: 5) }
    check(urls[2].contains("route/v4?point=21.000000,105.800000&point=21.020000,105.820000&vehicle=motorcycle") && urls[2].contains("heading=350"), urls[2])
    for (code, want) in [(0, VietMap.Failure.offline), (401, .badKey), (423, .quota), (429, .busy), (500, .server(500))] {
        if case .failure(let x) = with(code, Data("Your request is limited".utf8), { await VietMap.search("abc", near: nil, access: .key("K1")) }) { check(x == want, "HTTP \(code)") } else { check(false, "HTTP \(code)") }
    }
}

// ---------------------------------------------------------------- ban do VIETMAP (muc 15, lop road / water / landuse) va doi nguon
do {
    func vi(_ v: Int) -> [UInt8] { var u = UInt64(v), o: [UInt8] = []; while u > 127 { o.append(UInt8(u & 127) | 128); u >>= 7 }; o.append(UInt8(u)); return o }
    func blk(_ n: Int, _ b: [UInt8]) -> [UInt8] { vi(n << 3 | 2) + vi(b.count) + b }
    func z(_ v: Int) -> Int { v < 0 ? -2 * v - 1 : 2 * v }
    func geom(_ p: [(Int, Int)], _ ring: Bool) -> [UInt8] {
        var o = vi(1 << 3 | 1) + vi(z(p[0].0)) + vi(z(p[0].1)) + vi((p.count - 1) << 3 | 2)
        for i in 1..<p.count { o += vi(z(p[i].0 - p[i - 1].0)) + vi(z(p[i].1 - p[i - 1].1)) }
        return o + (ring ? vi(1 << 3 | 7) : [])
    }
    typealias F = (cls: String, num: [(String, Int)], type: Int, pts: [(Int, Int)])
    func layer(_ name: String, _ fs: [F]) -> [UInt8] {
        var keys = ["class"], vals: [[UInt8]] = [], body: [UInt8] = []
        for f in fs {
            var tags: [UInt8] = []
            vals.append(blk(1, Array(f.cls.utf8))); tags += vi(0) + vi(vals.count - 1)
            for (k, v) in f.num { if !keys.contains(k) { keys.append(k) }; vals.append(vi(4 << 3) + vi(v)); tags += vi(keys.firstIndex(of: k)!) + vi(vals.count - 1) }
            body += blk(2, blk(2, tags) + vi(3 << 3) + vi(f.type) + blk(4, geom(f.pts, f.type == 3)))
        }
        return blk(3, blk(1, Array(name.utf8)) + body + keys.flatMap { blk(3, Array($0.utf8)) } + vals.flatMap { blk(4, $0) } + vi(5 << 3) + vi(4096))
    }
    let sq = [(100, 100), (1100, 100), (1100, 1100), (100, 1100)], ln = [(0, 2000), (4096, 2000)]
    let pbf = Data(layer("road", [("trunk", [], 2, ln), ("trunk", [("ramp", 1)], 2, ln), ("tertiary", [("brunnel", 1)], 2, ln), ("minor", [], 2, ln), ("path", [], 2, ln), ("minor", [("brunnel", 9)], 2, ln), ("ferry", [], 2, ln), ("minor_construction", [], 2, ln)])
        + layer("poi", [("cafe", [], 2, ln)]) + layer("water", [("", [("type", 1)], 3, sq)]) + layer("landuse", [("park", [], 3, sq), ("residential", [], 3, sq)]))
    let t15 = TileID.containing(lat: 21.0285, lon: 105.8522, z: 15), slim = MVT.strip(pbf, .vietmap), a = MVT.decode(slim, tile: t15, .vietmap)
    check(a.map { $0.cls } == [4, 3, 2, 1, 0, 8, 9], "loai net \(a.map { $0.cls })"); check(slim.count < pbf.count, "bo lop poi")
    let p0 = t15.lonLat(0, 0), p1 = t15.lonLat(1, 1); check(p0.0 <= 105.8522 && p1.0 > 105.8522 && p0.1 >= 21.0285 && p1.1 < 21.0285 && abs((p1.0 - p0.0) - 360.0 / 32768) < 1e-9, "o muc 15")
    check(MVT.decode(pbf, tile: TileID(x: 1, y: 1)).count == 1, "luoc do cu chi lay lop water")

    // Kho ban do: nguon VIETMAP co khoa; roi may chu tu choi khoa -> tu quay ve OpenFreeMap, khong lo khoa trong nhat ky
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vmtest\(getpid())"); try? FileManager.default.removeItem(at: dir)
    var asked: [String] = [], deny = false, logs: [String] = []; let lk = NSLock()
    let src = MapTileStore.Source(id: "vm1", name: "VIETMAP", folder: "vm15", zoom: 15, schema: .vietmap, index: "https://m/style.json?apikey=BIMAT", suffix: "?apikey=BIMAT", days: 7, isPrivate: true)
    let st = MapTileStore(directory: dir.appendingPathComponent("ofm14"), fetch: { u, done in
        lk.lock(); asked.append(u); let no = deny; lk.unlock()
        if u.contains("style.json") { done(200, Data("{\"sources\":{\"openmaptiles\":{\"type\":\"vector\",\"tiles\":[\"https://m/t/{z}/{x}/{y}.pbf\"]}}}".utf8)) }
        else if u == MapTileStore.tileJSON { done(200, Data("{\"tiles\":[\"https://o/{z}/{x}/{y}.pbf\"]}".utf8)) }
        else if u.hasPrefix("https://m/") && no { done(403, nil) } else { done(200, pbf) }
    })
    st.onLog = { logs.append($0) }
    let fr = EnuFrame(lat: 21.0285, lon: 105.8522)
    func spin(_ s: Double, _ ok: () -> Bool) { let e = Date().addingTimeInterval(s); while Date() < e && !ok() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
    func ready(_ c: CellID) -> Bool { if case .pending = st.cell(c) { return false }; return true }
    st.use(src); st.begin(frame: fr); st.want([CellID(x: 0, y: 0)]); spin(4) { ready(CellID(x: 0, y: 0)) }
    check(ready(CellID(x: 0, y: 0)), "co o tu VIETMAP"); lk.lock(); check(asked.contains { $0.hasPrefix("https://m/t/15/") && $0.hasSuffix(".pbf?apikey=BIMAT") }, "dia chi o \(asked)"); deny = true; lk.unlock()
    st.want([CellID(x: 20, y: 0)]); spin(4) { ready(CellID(x: 20, y: 0)) }
    lk.lock(); check(asked.contains { $0.hasPrefix("https://o/14/") }, "quay ve OpenFreeMap"); let n = asked.count; lk.unlock(); check(ready(CellID(x: 20, y: 0)), "van co ban do")
    st.use(src); st.want([CellID(x: 40, y: 0)]); spin(4) { ready(CellID(x: 40, y: 0)) }; lk.lock(); check(!asked[n...].contains { $0.hasPrefix("https://m/") }, "khong hoi lai nguon da tu choi"); lk.unlock()
    check(!logs.contains { $0.contains("BIMAT") } && !logs.isEmpty, "nhat ky khong co khoa \(logs)")
    check(!(UserDefaults.standard.string(forKey: "ofm.template") ?? "").contains("BIMAT"), "khong luu khoa xuong may"); try? FileManager.default.removeItem(at: dir)

    // May chu chung
    let sv = VietMap.Access.server(base: "https://s.vn", token: "TK"), rq = VietMap.request("route/v4", [("point", "21,105")], sv, timeout: 5)!
    check(rq.url!.absoluteString == "https://s.vn/v1/route?point=21,105" && rq.value(forHTTPHeaderField: "Authorization") == "Bearer TK", rq.url!.absoluteString)
    check(VietMap.tidyCode(" ttsd 7k2m-9qxf4hrt ") == "TTSD-7K2M-9QXF-4HRT", "ma")
    for (code, want) in [(401, VietMap.Failure.inactive), (402, .usedUp), (423, .quota)] {
        VietMap.testFetch = { _ in (code, Data()) }; var out: Result<[VietMap.Hit], VietMap.Failure>!; syncWait { out = await VietMap.search("abc", near: nil, access: sv) }; VietMap.testFetch = nil
        if case .failure(let x) = out! { check(x == want, "may chu \(code)") } else { check(false, "may chu \(code)") }
    }
}

print("\(checks) kiem tra, \(fails) loi")
exit(fails == 0 ? 0 : 1)

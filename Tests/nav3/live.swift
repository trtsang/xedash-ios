import Foundation

/// Hoi THAT may chu chi duong bang dung ma cua app (chay tren may Mac cua GitHub luc dung app, khong chan ban dung neu may chu ban).
/// Cac cap diem di / den la noi o to bi dua len duong cam xe may (kiem tra 29/12/2026).
func liveCheck() -> Int32 {
    struct Trip { var title: String; var a: (lat: Double, lon: Double); var b: (lat: Double, lon: Double); var banned: String }
    let trips = [
        Trip(title: "Ngã Tư Sở → Minh Khai (Vành đai 2 trên cao)", a: (21.003, 105.819), b: (20.997, 105.865), banned: "Vành đai 2"),
        Trip(title: "Mai Dịch → Giải Phóng (Vành đai 3 trên cao)", a: (21.037, 105.775), b: (20.981, 105.841), banned: "Vành đai 3"),
        Trip(title: "Nhật Tân → Nội Bài (Võ Nguyên Giáp)", a: (21.10, 105.82), b: (21.21, 105.80), banned: "Võ Nguyên Giáp"),
        Trip(title: "Quận 1 → Phú Hữu (cao tốc Long Thành)", a: (10.774, 106.70), b: (10.80, 106.80), banned: "CT.29"),
        Trip(title: "Hà Đông → Hồ Gươm", a: (20.971, 105.779), b: (21.029, 105.852), banned: "Vành đai 2"),
        Trip(title: "Long Biên → Cầu Giấy", a: (21.045, 105.875), b: (21.036, 105.790), banned: "Vành đai 2"),
        Trip(title: "Gò Vấp → Quận 7", a: (10.838, 106.665), b: (10.730, 106.722), banned: "CT.29"),
    ]
    var bad: Int32 = 0
    func text(_ r: Valhalla.Answer) -> String {
        let f = EnuFrame(lat: r.route.lat[0], lon: r.route.lon[0])
        var s = [0.0]
        for i in 1..<r.route.lat.count { s.append(s[i - 1] + Poly.dist(Vec2(f.x(r.route.lon[i - 1]), f.y(r.route.lat[i - 1])), Vec2(f.x(r.route.lon[i]), f.y(r.route.lat[i])))) }
        let p = zip(r.route.lon, r.route.lat).map { Vec2(f.x($0), f.y($1)) }, m = r.route.mans
        func far(_ k: Int) -> String { k + 1 < m.count ? Valhalla.farAngle(p, at: m[k].index, next: s[m[k + 1].index] - s[m[k].index]).map { "/\(Int($0))" } ?? "" : "" }
        return "\(Int(r.route.totalM)) m, \(Int(r.route.timeS / 60)) phút, cao tốc \(Int(r.motorwayM)) m: " + m.indices.map { "\(Int(s[m[$0].index]))m \(m[$0].type)(\(m[$0].angle)\(far($0))\(m[$0].exitNo > 0 ? ",ra \(m[$0].exitNo)" : "")) \(m[$0].name)" }.joined(separator: " | ")
    }
    func say(_ ok: Bool, _ t: String) { if !ok { bad += 1 }; print("LIVE \(ok ? "OK" : "SAI") \(t)") }
    syncWait {
        // Dang chay ma lo cho re: gui kem huong xe thi tuyen moi khong duoc bat quay dau ngay. Duong hai chieu o Khuong Dinh (Ha Noi): lay chieu tuyen
        // tu nhien di ra, roi hoi lai nhu xe dang chay dung chieu do va dang chay nguoc lai.
        let at = (lat: 20.990, lon: 105.8155), to = (lat: 21.029, lon: 105.852)
        func ask(_ h: Double?) async -> Nav3RouteInput? { if case .ok(let r) = await Valhalla.bikeRoute(from: at, heading: h, to: to, destination: "Đích", avoidToll: false, english: false, timeout: 12) { return r.route }; return nil }
        if let r0 = await ask(nil) {
            let f = EnuFrame(lat: r0.lat[0], lon: r0.lon[0]), p = zip(r0.lon, r0.lat).map { Vec2(f.x($0), f.y($1)) }
            let street = Poly.bearing(TurnText.walk(p, from: 0, dir: 1, dist: 3), TurnText.walk(p, from: 0, dir: 1, dist: 25))
            var ok = true, out = ["không gửi hướng: ra hướng \(Int(street))°, \(Int(r0.totalM)) m"]
            for h in [street, (street + 180).truncatingRemainder(dividingBy: 360)] {
                guard let r = await ask(h) else { ok = false; out.append("\(Int(h))°: không trả lời"); continue }
                let b = Nav3Driver.startsBackwards(r, gps: GpsSample(lat: at.lat, lon: at.lon, speed: 9, course: h, accuracy: 5, time: 0))
                if b { ok = false }
                out.append("xe chạy \(Int(h))°: \(b ? "QUAY ĐẦU" : "đi tiếp"), \(Int(r.totalM)) m")
            }
            say(ok, "Lỡ chỗ rẽ, gửi kèm hướng xe: " + out.joined(separator: " | "))
        } else { say(false, "Lỡ chỗ rẽ: không trả lời") }
        for (i, t) in trips.enumerated() {          // tung cau mot, cach nhau toi thieu 1 giay (Valhalla tu gian)
            let t0 = Date()
            let r = await Valhalla.bikeRoute(from: t.a, heading: nil, to: t.b, destination: "Đích", avoidToll: false, english: false, timeout: 12)
            guard case .ok(let bike) = r else { say(false, "\(t.title): \(r)"); continue }
            let names = bike.route.mans.map { $0.name }
            say(bike.motorwayM == 0 && !names.contains { $0.contains(t.banned) }, "\(t.title) [\(Int(Date().timeIntervalSince(t0) * 1000)) ms] XE MÁY " + text(bike))
            if i == 1 {                                   // o to: phai dinh cao toc, roi bat may chu tranh cac diem lay mau -> phai het
                let q = Valhalla.body(from: t.a, heading: nil, to: t.b, vehicle: .car, avoidHighway: false, avoidToll: false, english: false)
                guard case .ok(let car) = await Valhalla.ask(q, destination: "Đích", english: false, timeout: 12) else { say(false, "Ô TÔ không trả lời"); continue }
                let dirty = car.motorwayM > 3000 && car.motorway.count >= 3
                let q2 = Valhalla.body(from: t.a, heading: nil, to: t.b, vehicle: .car, avoidHighway: false, avoidToll: false, exclude: car.motorway, english: false)
                let r2 = await Valhalla.ask(q2, destination: "Đích", english: false, timeout: 12)
                if case .ok(let c2) = r2 { say(dirty && c2.motorwayM < car.motorwayM * 0.5, "Ô TÔ cùng điểm: \(Int(car.motorwayM)) m cao tốc; bắt tránh \(car.motorway.count) điểm thì còn \(Int(c2.motorwayM)) m") } else { say(false, "bắt tránh điểm: \(r2)") }
            }
        }
    }
    return bad
}

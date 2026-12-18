import CoreLocation
import Foundation
import MapKit

/// Bo nao dan duong: giu tuyen, theo doi vi tri, tinh goi du lieu, gui moi giay, mo phong.
final class Navigator: ObservableObject {
    @Published var destination: MKMapItem?
    @Published var plan: RoutePlan?
    @Published var packet: NavPacket?
    @Published var lastSent: Data?
    @Published var sentCount = 0
    @Published var isNavigating = false
    @Published var simulate = false
    @Published var message = ""
    @Published var offRoute = false
    @Published var currentCoord: CLLocationCoordinate2D?
    @Published var currentHeading: Double = 0
    @Published var currentSpeedKmh: Double = 0
    @Published var followTick = 0

    /// Noi nhan goi du lieu (Phan 2 se noi vao Bluetooth).
    var onSend: ((Data) -> Void)?

    private var hint = 0
    private var offRouteSince: Date?
    private var rerouting = false
    private var lastRerouteAt = Date.distantPast
    private var lastLocation: CLLocation?
    private var sendTimer: Timer?
    private var simTimer: Timer?
    private var simDist = 0.0
    private let simSpeed = 30.0 / 3.6   // 30 km/h

    // MARK: Tinh tuyen

    @MainActor
    func computeRoute(from start: CLLocationCoordinate2D?) async {
        guard let dest = destination else { return }
        guard let start = start else {
            message = "Chưa có vị trí GPS. Đợi một chút rồi thử lại."
            return
        }
        message = "Đang tính đường..."
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
        req.destination = dest
        req.transportType = .automobile
        do {
            let res = try await MKDirections(request: req).calculate()
            guard let route = res.routes.first else {
                message = "Không tìm thấy đường đi."
                return
            }
            plan = RoutePlan(route: route, destinationName: dest.name ?? "Dich")
            hint = 0
            message = ""
        } catch {
            message = "Lỗi tính đường: \(error.localizedDescription)"
        }
    }

    // MARK: Bat dau / dung

    func start() {
        guard plan != nil else { return }
        isNavigating = true
        offRoute = false
        offRouteSince = nil
        hint = 0
        stopTimers()
        sendTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tickSend()
        }
        if simulate {
            simDist = 0
            simTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.tickSim()
            }
        }
    }

    func stop() {
        isNavigating = false
        stopTimers()
        packet = nil
        offRoute = false
        let clear = NavPacket.clearPacket()
        lastSent = clear
        onSend?(clear)
    }

    func clearRoute() {
        stop()
        plan = nil
        destination = nil
        message = ""
    }

    private func stopTimers() {
        sendTimer?.invalidate(); sendTimer = nil
        simTimer?.invalidate(); simTimer = nil
    }

    // MARK: Vi tri

    func ingestReal(_ loc: CLLocation) {
        guard !(isNavigating && simulate) else { return }
        ingest(loc)
    }

    private func tickSim() {
        guard let plan = plan else { return }
        simDist += simSpeed * 0.5
        if simDist >= plan.total {
            simDist = plan.total
        }
        let (c, brg) = plan.coordinate(atDistance: simDist)
        let loc = CLLocation(coordinate: c, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                             course: brg, speed: simSpeed, timestamp: Date())
        ingest(loc)
        if simDist >= plan.total { message = "Mô phỏng đã đến nơi." }
    }

    private func ingest(_ loc: CLLocation) {
        lastLocation = loc
        currentCoord = loc.coordinate
        currentSpeedKmh = max(0, loc.speed) * 3.6
        if loc.course >= 0 { currentHeading = loc.course }
        followTick += 1
        guard isNavigating, let plan = plan else { return }

        let p = plan.progress(of: loc.coordinate, hint: hint)
        hint = p.segment
        packet = plan.packet(along: p.along)

        // Lech tuyen > 60 m lien tuc > 4 s thi tinh lai (khong ap dung khi mo phong).
        if p.offset > 60 && !simulate {
            offRoute = true
            if offRouteSince == nil { offRouteSince = Date() }
            if let since = offRouteSince, Date().timeIntervalSince(since) > 4,
               !rerouting, Date().timeIntervalSince(lastRerouteAt) > 10 {
                rerouting = true
                lastRerouteAt = Date()
                let from = loc.coordinate
                Task { @MainActor in
                    await self.computeRoute(from: from)
                    self.rerouting = false
                    self.offRouteSince = nil
                    self.offRoute = false
                }
            }
        } else {
            offRoute = false
            offRouteSince = nil
        }
    }

    // MARK: Gui

    private func tickSend() {
        guard isNavigating, let pk = packet else { return }
        let d = pk.encode()
        lastSent = d
        sentCount += 1
        onSend?(d)
    }
}

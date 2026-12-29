import MapKit
import SwiftUI

struct ContentView: View {
    @AppStorage("appLang") private var appLang = "vi"   // doc de giao dien dung lai khi doi ngon ngu
    @EnvironmentObject private var loc: LocationService
    @EnvironmentObject private var ble: BLEManager
    @EnvironmentObject private var wifi: WifiLink
    @EnvironmentObject private var nav: Navigator
    @ObservedObject private var dev = DevSettings.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            mapLayer
            VStack(spacing: 8) {
                topBar
                if !results.isEmpty && !nav.isNavigating { resultList }
                Spacer()
                bottomPanel
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { loc.start() }
        .onDisappear { loc.stop() }   // roi man hinh ban do: tat GPS (tru khi dang dan duong)
        .onChange(of: nav.followTick) { _, _ in
            guard scenePhase == .active, nav.isNavigating, let c = nav.currentCoord else { return }
            // 1 lan/giay (khop nhip cap nhat), ban do phang: truoc day nghieng 3D 50 do + cap nhat 2 lan/giay lam GPU/RAM luon day
            withAnimation(.linear(duration: 1.0)) {
                camera = .camera(MapCamera(centerCoordinate: c, distance: 700,
                                           heading: nav.currentHeading, pitch: 35))
            }
        }
        .onChange(of: scenePhase) { _, p in
            // Quay lai app: dua camera ve cho xe dang o (ban do vua duoc tao lai)
            if p == .active, nav.isNavigating, let c = nav.currentCoord {
                camera = .camera(MapCamera(centerCoordinate: c, distance: 700, heading: nav.currentHeading, pitch: 35))
            }
        }
    }

    /// Nen tam cho cac khung chu/nut (khong dung hieu ung lam mo `.regularMaterial`: no phai ve lai lop mo tren ban do
    /// moi khung hinh khi ban do dang chuyen dong, rat ton GPU).
    private var panelFill: Color { Color(.systemBackground).opacity(0.94) }

    // MARK: Ban do

    @ViewBuilder
    private var mapLayer: some View {
        if scenePhase == .background {
            // Xuong nen: go han ban do 3D khoi bo nho (MapKit an hang tram MB). Dan duong va gui board van chay ngam.
            Color(.systemBackground).ignoresSafeArea()
        } else {
            liveMap
        }
    }

    private var liveMap: some View {
        Map(position: $camera) {
            UserAnnotation()
            if let plan = nav.plan {
                MapPolyline(coordinates: plan.displayCoords).stroke(.blue, lineWidth: 6)
            }
            if let dest = nav.destination {
                Marker(dest.name ?? L("Đích"), coordinate: dest.placemark.coordinate)
            }
            if dev.unlocked && dev.showOSM {
                ForEach(Array(nav.osmWaters.enumerated()), id: \.offset) { _, ring in
                    MapPolygon(coordinates: ring).foregroundStyle(.cyan.opacity(0.35))
                }
                ForEach(Array(nav.osmRoads.enumerated()), id: \.offset) { _, way in
                    MapPolyline(coordinates: way).stroke(.orange, lineWidth: 2)
                }
            }
            if nav.isNavigating && nav.simulate, let c = nav.currentCoord {
                Annotation("", coordinate: c) {
                    Circle().fill(.orange).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: nav.isNavigating ? .excludingAll : .all))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
        .ignoresSafeArea()
        .onTapGesture { focused = false }
    }

    // MARK: Tim dich

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .background(panelFill, in: Circle())
            }
            if nav.isNavigating {
                Text("Đang dẫn đường").font(.subheadline.bold())
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(panelFill, in: Capsule())
                Spacer()
            } else {
                searchBar
            }
        }
    }

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Tìm điểm đến (địa chỉ, quán, địa danh)", text: $query)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
            if searching { ProgressView() }
            if !query.isEmpty {
                Button { query = ""; results = [] } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(panelFill, in: RoundedRectangle(cornerRadius: 12))
    }

    private var resultList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(results, id: \.self) { item in
                    Button {
                        focused = false
                        results = []
                        nav.destination = item
                        Task { @MainActor in
                            await nav.computeRoute(from: loc.location?.coordinate)
                            if let plan = nav.plan {
                                // Khung nhin an toan: huu han, khong vuot the gioi (MapKit sap neu rect NaN / qua lon)
                                let r = plan.polyline.boundingMapRect
                                if !r.isNull, r.width.isFinite, r.height.isFinite {
                                    let big = r.insetBy(dx: -max(r.width * 0.3, 800), dy: -max(r.height * 0.5, 800))
                                    let fit = big.intersection(MKMapRect.world)
                                    if !fit.isNull, fit.width > 100, fit.height > 100 { camera = .rect(fit) }
                                }
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name ?? L("Không tên")).font(.headline).foregroundStyle(.primary)
                            Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                    Divider()
                }
            }
        }
        .frame(maxHeight: 280)
        .background(panelFill, in: RoundedRectangle(cornerRadius: 12))
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        defer { searching = false }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        if let c = loc.location?.coordinate {
            req.region = MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
        let res = try? await MKLocalSearch(request: req).start()
        results = res?.mapItems ?? []
        if results.isEmpty { nav.message = Lf("Không tìm thấy kết quả cho \"%@\".", q) } else { nav.message = "" }
    }

    // MARK: Bang duoi

    @ViewBuilder
    private var bottomPanel: some View {
        VStack(spacing: 10) {
            if loc.status == .denied || loc.status == .restricted {
                Text("Chưa cấp quyền vị trí. Vào Cài đặt > TTS Dash > Vị trí để bật.")
                    .font(.footnote).foregroundStyle(.red)
            }
            if !nav.message.isEmpty {
                Text(nav.message).font(.footnote).foregroundStyle(.secondary)
            }
            if nav.isNavigating { packetCard }
            if let plan = nav.plan {
                if !nav.isNavigating {
                    HStack {
                        Text("\(distanceText(plan.total)) • \(safeInt((plan.travelTime / 60).rounded(.up))) phút")
                            .font(.headline)
                        Spacer()
                    }
                    if plan.source != .apple {
                        Text(plan.source == .bike ? L("Đường cho xe máy • dữ liệu © OpenStreetMap") : L("Dữ liệu đường © OpenStreetMap"))
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if dev.unlocked {
                        Toggle("Mô phỏng chạy \(Int(dev.simSpeedKmh)) km/h (Dev)", isOn: $nav.simulate)
                            .font(.subheadline)
                    }
                    HStack {
                        Button("Bắt đầu dẫn đường") { nav.start() }
                            .buttonStyle(.borderedProminent)
                        Button("Hủy tuyến", role: .destructive) { nav.clearRoute() }
                            .buttonStyle(.bordered)
                    }
                } else {
                    Button("Dừng dẫn đường", role: .destructive) { nav.stop() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(panelFill, in: RoundedRectangle(cornerRadius: 16))
        .opacity(shouldShowPanel ? 1 : 0)
        .allowsHitTesting(shouldShowPanel)
    }

    private var shouldShowPanel: Bool {
        nav.plan != nil || !nav.message.isEmpty || loc.status == .denied
    }

    private var packetCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let p = nav.packet {
                HStack(spacing: 14) {
                    Image(systemName: p.kind.symbol).font(.system(size: 44, weight: .bold))
                        .frame(width: 56)
                    VStack(alignment: .leading) {
                        Text(distanceText(Double(p.distanceToTurn))).font(.system(size: 30, weight: .bold))
                        Text(p.kind.label(exitNo: p.exitNo)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("\(p.etaMinutes) phút").font(.headline)
                        Text(distanceText(Double(p.remainingMeters))).font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(p.street.isEmpty ? " " : p.street).font(.footnote).lineLimit(2)
            } else {
                Text("Đang chờ vị trí GPS...").font(.subheadline)
            }
            if nav.offRoute {
                Text("Lệch tuyến, đang tính lại...").font(.footnote).foregroundStyle(.orange)
            }
            if dev.unlocked {
                Divider()
                Text(statusLine)
                    .font(.caption2).foregroundStyle(.secondary)
                if !nav.boardMap.isEmpty {
                    Text(Lf("Bản đồ trên board: %@", nav.boardMap)).font(.caption2).foregroundStyle(.secondary)
                }
                Text(verbatim: "RAM \(MemInfo.footprintMB()) MB")
                    .font(.caption2).foregroundStyle(.secondary)
                if let d = nav.lastSent {
                    Text(d.hexString).font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }
    }

    private var statusLine: String {
        let speed = safeInt(nav.currentSpeedKmh)
        let linked = ble.link == .ready || wifi.isReady
        let boardText = linked ? Lf("đã gửi %lld gói tới board", nav.sentCount) : L("chưa kết nối board (chỉ xem thử)")
        let err = nav.sideStatus.isEmpty ? "" : Lf(" (lỗi tải: %@)", nav.sideStatus)
        return Lf("Tốc độ %lld km/h • %@ • bản đồ %lld điểm • đường nhánh %lld", speed, boardText, nav.mapPointCount, nav.sideRoadCount) + err
    }

    private func distanceText(_ m: Double) -> String {
        if m >= 1000 { return String(format: "%.1f km", m / 1000) }
        return "\(safeInt(m.rounded())) m"
    }
}


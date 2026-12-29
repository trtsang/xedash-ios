import CoreBluetooth
import SwiftUI
import UIKit

/// Cac bo phan chinh (Bluetooth, Wi-Fi thu nghiem, bo nao dan duong, GPS) duoc tao va noi voi nhau NGAY khi tien trinh
/// khoi dong, khong phu thuoc man hinh: neu iOS tat app giua chuyen di roi mo lai o che do nen (su kien vi tri),
/// dan duong va gui chi dan toi board van tiep tuc ma khong can giao dien.
final class AppCore {
    static let shared = AppCore()
    let ble = BLEManager()
    let wifi = WifiLink()
    let nav = Navigator()
    let loc = LocationService()
    private var wired = false

    /// Noi cac thanh phan voi nhau (chi chay mot lan).
    func wire() {
        guard !wired else { return }
        wired = true
        let background = UIApplication.shared.applicationState == .background
        RunState.background = background
        CrashReporter.shared.start()
        AppLog.shared.add("APP", "\(background ? "Mở lại ở chế độ nền" : "Mở app"), phiên bản \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"), RAM \(MemInfo.footprintMB()) MB")
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            AppLog.shared.add("RAM", "iOS CẢNH BÁO THIẾU BỘ NHỚ, app đang dùng \(MemInfo.footprintMB()) MB")
            URLCache.shared.removeAllCachedResponses()
            AppLog.shared.trimMemory()
        }
        if CBManager.authorization == .allowedAlways { ble.activate() }
        let nav = self.nav, ble = self.ble, wifi = self.wifi, loc = self.loc
        loc.onLocation = { nav.ingestReal($0) }
        // GPS chi chay khi can (xem LocationService): dan duong -> do chinh xac cao + chay nen; ket thuc -> tat (tru khi man hinh ban do dang mo).
        nav.onStarted = {
            loc.setNavigating(true)
            loc.refreshRelaunchMonitoring()
        }
        nav.onStopped = {
            loc.setNavigating(false)
            loc.refreshRelaunchMonitoring()
        }
        nav.onSend = { d in
            if wifi.isReady { wifi.send(d) } else { ble.sendNav(d) }
        }
        nav.isBusy = { !wifi.isReady && ble.hasBacklog }
        nav.extraStats = { ble.takeStats() }
        nav.dropEpochProvider = { ble.dropEpoch }
        nav.protoProvider = { wifi.isReady ? 1 : ble.boardProto }   // Wi-Fi toi may tinh gia lap: luon giao thuc 1
        nav.legacyLink = { wifi.isReady || (ble.link == .ready && (ble.boardProto == 1 || ble.boardProto == 2)) }
        nav.onKick = { ble.pumpNav() }
        ble.navPull = { nav.nextBoardPacket(maxWrite: $0) }
        ble.onProto = { nav.boardConnected(proto: $0) }
        ble.onNavAck = { nav.boardAck(kind: $0, id: $1, status: $2, detail: $3) }
        ble.onNavLinkLost = { nav.boardDisconnected() }
        nav.setBackground(background)
        // Anh bia nhac: board bao ten bai, app tim anh tren internet roi gui xuong board
        let art = ArtworkFetcher.shared
        art.ble = ble
        ble.onNowPlaying = { art.handle($0) }
        ble.onArtAck = { art.ack(key: $0, status: $1) }
        ble.onSessionEnded = { art.reset() }
        nav.maxWriteProvider = { wifi.isReady ? 240 : ble.maxWrite }
        // Khong bat GPS luc khoi dong. Chi khi con chuyen di dang luu (iOS tat app giua chuyen roi mo lai / nguoi dung mo lai app)
        // thi bat toi da 2 phut de tinh lai tuyen va dan duong tiep. Khong co chuyen di thi huy luon su kien "doi vi tri lon" (xem LocationService).
        loc.setForeground(!background)
        loc.refreshRelaunchMonitoring()
        if TripStore.load() != nil { loc.beginResumeWindow() }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppCore.shared.wire()
        if application.applicationState == .background { AppLog.shared.markCleanExit(true) }
        return true
    }
}

@main
struct TTSDashApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var ble = AppCore.shared.ble
    @StateObject private var wifi = AppCore.shared.wifi
    @StateObject private var nav = AppCore.shared.nav
    @StateObject private var loc = AppCore.shared.loc
    @AppStorage("appTheme") private var appTheme = 0
    @AppStorage("appLang") private var appLang = "vi"
    @Environment(\.scenePhase) private var scenePhase

    private var scheme: ColorScheme? {
        switch appTheme {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(ble)
                .environmentObject(wifi)
                .environmentObject(nav)
                .environmentObject(loc)
                .preferredColorScheme(scheme)
                .environment(\.locale, Locale(identifier: appLang))
                .onAppear { AppCore.shared.wire() }
                .onChange(of: scenePhase) { _, p in phaseChanged(p) }
                .onChange(of: ble.link) { _, new in AppLog.shared.add("BLE", "trạng thái: \(new)") }
                .onChange(of: ble.info) { _, new in if !new.isEmpty { AppLog.shared.add("BLE", new) } }
                .onChange(of: wifi.status) { _, new in if !new.isEmpty { AppLog.shared.add("WIFI", new) } }
                .onChange(of: nav.message) { _, new in if !new.isEmpty { AppLog.shared.add("NAV", new) } }
                .onChange(of: nav.sideRoadCount) { _, new in AppLog.shared.add("DUONG", "đường nhánh OSM đã tải: \(new) đoạn") }
                .onChange(of: nav.sideStatus) { _, new in if !new.isEmpty { AppLog.shared.add("LOI", "tải đường nhánh lỗi: \(new)") } }
                .onChange(of: loc.status) { _, new in AppLog.shared.add("GPS", "quyền vị trí: \(new.rawValue)") }
        }
    }

    /// Doi trang thai app: xuong nen thi giai phong bo nho (iOS giet app an nhieu RAM truoc); GPS do LocationService quyet dinh.
    private func phaseChanged(_ p: ScenePhase) {
        AppLog.shared.markCleanExit(p != .active)
        AppLog.shared.add("APP", "trạng thái app: \(p), RAM \(MemInfo.footprintMB()) MB")
        if p == .background { RunState.background = true }
        if p == .active { RunState.background = false }
        nav.setBackground(RunState.background)
        switch p {
        case .background:
            AppLog.shared.trimMemory()
            URLCache.shared.removeAllCachedResponses()
            loc.setForeground(false)   // khong dan duong thi GPS tat; dang dan duong thi van chay nen
        case .active:
            loc.setForeground(true)    // man hinh ban do dang mo thi GPS tu bat lai
        default:
            break
        }
    }
}

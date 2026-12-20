import CoreBluetooth
import SwiftUI

@main
struct TTSDashApp: App {
    @StateObject private var ble = BLEManager()
    @StateObject private var wifi = WifiLink()
    @StateObject private var nav = Navigator()
    @StateObject private var loc = LocationService()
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
                .onAppear { wire() }
                .onChange(of: scenePhase) { _, p in AppLog.shared.markCleanExit(p != .active) }
                .onChange(of: ble.link) { _, new in AppLog.shared.add("BLE", "trạng thái: \(new)") }
                .onChange(of: ble.info) { _, new in if !new.isEmpty { AppLog.shared.add("BLE", new) } }
                .onChange(of: wifi.status) { _, new in if !new.isEmpty { AppLog.shared.add("WIFI", new) } }
                .onChange(of: nav.message) { _, new in if !new.isEmpty { AppLog.shared.add("NAV", new) } }
                .onChange(of: nav.sideRoadCount) { _, new in AppLog.shared.add("DUONG", "đường nhánh OSM đã tải: \(new) đoạn") }
                .onChange(of: nav.sideStatus) { _, new in if !new.isEmpty { AppLog.shared.add("LOI", "tải đường nhánh lỗi: \(new)") } }
                .onChange(of: loc.status) { _, new in AppLog.shared.add("GPS", "quyền vị trí: \(new.rawValue)") }
        }
    }

    /// Noi cac thanh phan voi nhau mot lan khi app mo.
    private func wire() {
        CrashReporter.shared.start()
        AppLog.shared.add("APP", "Mở app, phiên bản \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
        if CBManager.authorization == .allowedAlways { ble.activate() }
        loc.onLocation = { nav.ingestReal($0) }
        nav.onSend = { d in
            if wifi.isReady { wifi.send(d) } else { ble.sendNav(d) }
        }
        nav.isBusy = { !wifi.isReady && ble.hasBacklog }
        nav.maxWriteProvider = { wifi.isReady ? 240 : ble.maxWrite }
        loc.start()
    }
}

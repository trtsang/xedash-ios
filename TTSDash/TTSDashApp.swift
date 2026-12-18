import CoreBluetooth
import SwiftUI

@main
struct TTSDashApp: App {
    @StateObject private var ble = BLEManager()
    @StateObject private var wifi = WifiLink()
    @State private var entered = false
    @AppStorage("appTheme") private var appTheme = 0

    private var scheme: ColorScheme? {
        switch appTheme {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if entered {
                    MainTabs()
                } else {
                    GateView { entered = true }
                }
            }
            .environmentObject(ble)
            .environmentObject(wifi)
            .preferredColorScheme(entered ? scheme : .dark)
            .onAppear {
                if CBManager.authorization == .allowedAlways { ble.activate() }
            }
        }
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            ContentView()
                .tabItem { Label("Dẫn đường", systemImage: "location.fill") }
            SettingsView()
                .tabItem { Label("Cài đặt", systemImage: "gearshape.fill") }
        }
    }
}

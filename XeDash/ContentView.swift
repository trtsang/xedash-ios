import SwiftUI
import UIKit

// PHAN 1: app "Hello" chi de kiem tra duong ong build -> IPA -> cai len iPhone.
// So build tang moi lan CI chay, nen nhin so nay la biet dang chay ban moi nhat.
struct ContentView: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "location.north.circle.fill")
                .font(.system(size: 80))
                .foregroundStyle(.cyan)
            Text("Xe Dash")
                .font(.largeTitle.bold())
            Text("Phần 1: cài đặt thành công")
                .font(.headline)
                .foregroundStyle(.green)
            VStack(spacing: 6) {
                Text("Phiên bản \(version)  |  build \(build)")
                Text("iOS \(UIDevice.current.systemVersion)")
                Text(UIDevice.current.model)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}

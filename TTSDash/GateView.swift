import CoreBluetooth
import SwiftUI

/// Man hinh dau: bat buoc cap quyen Bluetooth va ket noi board truoc khi vao app.
struct GateView: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var wifi: WifiLink
    var onEnter: () -> Void
    @State private var passwordInput = ""
    @State private var showWifi = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 220)
                Text("Kết nối board để bắt đầu")
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                content
                Spacer(minLength: 8)
                wifiSection
                Button("Bỏ qua, dùng thử khi chưa có board") { onEnter() }
                    .font(.footnote)
                    .foregroundStyle(.gray)
            }
            .padding(20)
        }
        .preferredColorScheme(.dark)
        .onChange(of: ble.link) { _, new in
            if new == .ready { onEnter() }
        }
        .onChange(of: wifi.isReady) { _, new in
            if new { onEnter() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !ble.isActivated && ble.authorization == .notDetermined {
            step(text: "Ứng dụng cần Bluetooth để nói chuyện với board trên xe.")
            Button("Cấp quyền Bluetooth") { ble.activate() }
                .buttonStyle(.borderedProminent).tint(.red)
        } else if ble.authorization == .denied || ble.authorization == .restricted {
            step(text: "Quyền Bluetooth đang bị tắt. Bật trong Cài đặt > TTS Dash > Bluetooth.")
            Button("Mở Cài đặt") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent).tint(.red)
        } else if ble.radio == .poweredOff {
            step(text: "Bluetooth của iPhone đang tắt. Hãy bật Bluetooth rồi quay lại đây.")
        } else if ble.radio == .unsupported {
            step(text: "Thiết bị này không hỗ trợ Bluetooth LE.")
        } else {
            connectionContent
        }
    }

    @ViewBuilder
    private var connectionContent: some View {
        switch ble.link {
        case .wrongPassword:
            step(text: "Sai mật khẩu kết nối (mặc định là 0000). Nhập lại:")
            SecureField("Mật khẩu board", text: $passwordInput)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
            Button("Thử lại") { ble.retryAuth(with: passwordInput) }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(passwordInput.isEmpty)
        case .connecting, .discovering, .authenticating:
            ProgressView().tint(.white)
            step(text: ble.link == .authenticating ? "Đang xác thực..." : "Đang kết nối tới board...")
            if !ble.info.isEmpty { step(text: ble.info) }
        default:
            HStack(spacing: 8) {
                ProgressView().tint(.white)
                Text("Đang tìm board TTS Dash gần đây...").foregroundStyle(.white)
            }
            if ble.found.isEmpty {
                step(text: "Bật nguồn board và đưa iPhone lại gần.")
            } else {
                VStack(spacing: 8) {
                    ForEach(ble.found) { b in
                        Button {
                            ble.connect(b.peripheral)
                        } label: {
                            HStack {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                Text(b.name).font(.headline)
                                Spacer()
                                Text("\(b.rssi) dBm").font(.caption)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                            .foregroundStyle(.white)
                        }
                    }
                }
            }
            Button("Quét lại") { ble.startScan() }.foregroundStyle(.red)
            if !ble.info.isEmpty { step(text: ble.info) }
        }
    }

    /// Che do thu nghiem voi ban PC gia lap board (khong can Bluetooth).
    @ViewBuilder
    private var wifiSection: some View {
        DisclosureGroup(isExpanded: $showWifi) {
            VStack(spacing: 8) {
                Text("Dành cho bản PC giả lập: iPhone và máy tính dùng chung Wi-Fi, nhập địa chỉ IP hiện trong cửa sổ TTS Dash trên máy tính.")
                    .font(.caption).foregroundStyle(.gray)
                TextField("IP máy tính, vd 192.168.1.20", text: $wifi.host)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Kết nối qua Wi-Fi") { wifi.connect(to: wifi.host) }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .disabled(wifi.host.trimmingCharacters(in: .whitespaces).isEmpty)
                if !wifi.status.isEmpty {
                    Text(wifi.status).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Thử nghiệm qua Wi-Fi (bản PC)").font(.footnote).foregroundStyle(.gray)
        }
        .tint(.gray)
    }

    private func step(text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.gray)
    }
}

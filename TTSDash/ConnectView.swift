import CoreBluetooth
import SwiftUI

/// Man hinh ket noi board: cap quyen Bluetooth, quet, chon board, nhap mat khau.
struct ConnectView: View {
    @AppStorage("appLang") private var appLang = "vi"   // doc de giao dien dung lai khi doi ngon ngu
    @EnvironmentObject var ble: BLEManager
    @Environment(\.dismiss) private var dismiss
    @State private var passwordInput = ""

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
            }
            .padding(20)
        }
        .preferredColorScheme(.dark)
        .onChange(of: ble.link) { _, new in
            if new == .ready { dismiss() }
        }
        .onAppear {
            if ble.link == .ready { dismiss() }
            else if ble.isActivated && ble.link == .idle { ble.startScan() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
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
            if !ble.step.isEmpty { step(text: ble.step) }
            if !ble.info.isEmpty { step(text: ble.info) }
            Button("Hủy và thử lại") { ble.reconnect() }.foregroundStyle(.red)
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
                                if b.viaSystem {
                                    Text(L("đã nối với iPhone, bấm để dùng")).font(.caption)
                                } else {
                                    Text("\(b.rssi) dBm").font(.caption)
                                }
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

    private func step(text: String) -> some View {
        Text(L(text))
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.gray)
    }
}

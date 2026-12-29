import CoreLocation
import SwiftUI

/// Dev mode: dung thu khong can board, thu nghiem qua Wi-Fi (ban PC), xem nhat ky, chinh toc do mo phong.
struct DevView: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var wifi: WifiLink
    @EnvironmentObject var nav: Navigator
    @EnvironmentObject var loc: LocationService
    @ObservedObject private var dev = DevSettings.shared
    @ObservedObject private var log = AppLog.shared

    var body: some View {
        Form {
            Section {
                Toggle("Dùng thử khi chưa có board", isOn: $dev.trial)
            } header: {
                Text("Chế độ dùng thử")
            } footer: {
                Text("Bật lên thì mục Dẫn đường mở được dù chưa kết nối board. Dữ liệu vẫn được tính và ghi vào nhật ký nhưng không có nơi nhận.")
            }

            Section {
                Toggle("Yêu cầu iPhone ghép đôi khi nối board", isOn: $dev.requireANCS)
            } header: {
                Text("Ghép đôi Bluetooth (nhạc, tin nhắn)")
            } footer: {
                Text("Bật (mặc định): app báo iOS là board cần ANCS, iOS tự ghép đôi và hỏi chia sẻ thông báo ngay khi nối. Có hiệu lực từ lần nối sau. Tắt nếu iPhone cứ hiện hộp thoại ghép đôi liên tục.")
            }

            Section {
                TextField("IP máy tính 1, vd 192.168.1.20", text: $wifi.host)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField("IP máy tính 2 (dự phòng)", text: $wifi.host2)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if wifi.isReady {
                    Button("Ngắt kết nối Wi-Fi", role: .destructive) { wifi.disconnect() }
                } else {
                    Button("Kết nối qua Wi-Fi") { wifi.connect() }
                        .disabled(wifi.host.trimmingCharacters(in: .whitespaces).isEmpty && wifi.host2.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !wifi.status.isEmpty {
                    Text(wifi.status).font(.footnote).foregroundStyle(wifi.isReady ? .green : .orange)
                }
            } header: {
                Text("Thử nghiệm qua Wi-Fi (bản PC giả lập board)")
            } footer: {
                Text("iPhone và máy tính dùng chung Wi-Fi, nhập địa chỉ IP hiện trong cửa sổ TTS Dash trên máy tính (cổng 8765). Có thể nhập 2 IP (vd mạng nhà và mạng iPhone phát ra): app thử cả hai cùng lúc, IP nào thông thì dùng.")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bù trễ GPS")
                        Spacer()
                        Text(String(format: "%.2f s", dev.gpsLead)).bold().monospacedDigit()
                    }
                    Slider(value: $dev.gpsLead, in: 0...1.5, step: 0.05)
                    HStack {
                        ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { v in
                            Button(String(format: "%.2f", v)) { dev.gpsLead = v }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("Vị trí trên bản đồ của board")
            } footer: {
                Text("Mũi tên xe trên board chạy chậm hơn thực tế (qua chỗ rẽ rồi mà bản đồ chưa tới) thì tăng lên; chạy trước thực tế thì giảm xuống. Áp dụng ngay khi đang chạy. Cần firmware 0.31 trở lên.")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Tần số gửi bản đồ")
                        Spacer()
                        Text("\(Int(dev.mapHz)) lần/giây").bold().monospacedDigit()
                    }
                    Slider(value: $dev.mapHz, in: 4...20, step: 1)
                    HStack {
                        ForEach([4, 8, 10, 15, 20], id: \.self) { v in
                            Button("\(v)") { dev.mapHz = Double(v) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("Tốc độ gửi dữ liệu")
            } footer: {
                Text("Chỉ dùng cho board firmware cũ hơn 0.31 và bản giả lập trên máy tính (firmware mới tự vẽ bản đồ, app chỉ gửi vị trí). Mặc định 10 lần/giây. Khi Bluetooth bị nghẽn app tự bỏ khung cũ (số khung bị bỏ có trong log NAV). Đổi tần số có hiệu lực từ lần bắt đầu dẫn đường kế tiếp.")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Tốc độ xe giả lập")
                        Spacer()
                        Text("\(Int(dev.simSpeedKmh)) km/h").bold().monospacedDigit()
                    }
                    Slider(value: $dev.simSpeedKmh, in: 5...120, step: 1)
                    HStack {
                        ForEach([15, 30, 50, 80, 100], id: \.self) { v in
                            Button("\(v)") { dev.simSpeedKmh = Double(v) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("Thử chỉ đường")
            } footer: {
                Text("Áp dụng ngay cả khi đang chạy mô phỏng. Bật mô phỏng trong màn hình Dẫn đường (công tắc \"Mô phỏng chạy\" hiện khi đã chọn tuyến). Tốc độ này cũng được gửi tới board và quyết định mức zoom bản đồ.")
            }

            Section {
                Toggle("Vẽ dữ liệu OSM lên bản đồ điện thoại", isOn: $dev.showOSM)
            } header: {
                Text("Kiểm tra dữ liệu bản đồ")
            } footer: {
                Text("Cam = đường, xanh = hồ nước app lấy từ OpenStreetMap để gửi cho board. Đối chiếu với bản đồ Apple bên dưới để biết dữ liệu có khớp thực tế không (cần đang dẫn đường để tải).")
            }

            Section("Trạng thái") {
                row("Bluetooth", bleText)
                row("Wi-Fi (PC)", wifi.isReady ? "đã kết nối" : "chưa kết nối")
                row("Đang dẫn đường", nav.isNavigating ? (nav.simulate ? "có (mô phỏng)" : "có") : "không")
                row("Gói đã gửi", "\(nav.sentCount)")
                row("Đường nhánh OSM", "\(nav.sideRoadCount)" + (nav.sideStatus.isEmpty ? "" : " – lỗi: \(nav.sideStatus)"))
                row("Điểm bản đồ", "\(nav.mapPointCount)")
                row("Bản đồ trên board", nav.boardMap.isEmpty ? "–" : nav.boardMap)
                row("RAM app đang dùng", "\(MemInfo.footprintMB()) MB")
                row("Chạy nền / quyền vị trí", bgText)
                row("Chuyến đi đã lưu", TripStore.load() != nil ? "có (tự khôi phục nếu app bị tắt)" : "không")
                if let d = nav.lastSent {
                    Text(d.hexString).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
            }

            Section {
                NavigationLink {
                    LogView()
                } label: {
                    HStack {
                        Label("Xem nhật ký", systemImage: "list.bullet.rectangle")
                        Spacer()
                        Text("\(log.entries.count) dòng").foregroundStyle(.secondary)
                    }
                }
                ForEach(log.entries.suffix(4)) { e in
                    Text(log.line(e)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } header: {
                Text("Nhật ký")
            }

            Section {
                Button("Tắt Dev mode", role: .destructive) {
                    dev.trial = false
                    dev.unlocked = false
                }
            } footer: {
                Text("Mở lại bằng cách bấm logo TTS Dash 10 lần liên tục ở màn hình chính.")
            }
        }
        .navigationTitle("Dev mode")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var bgText: String {
        let modes = (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]) ?? []
        let perm: String
        switch loc.status {
        case .authorizedAlways: perm = "Luôn cho phép"
        case .authorizedWhenInUse: perm = "Khi dùng app"
        case .notDetermined: perm = "chưa hỏi"
        default: perm = "bị từ chối"
        }
        return "\(modes.isEmpty ? "THIẾU chế độ nền" : modes.joined(separator: " + ")) • vị trí: \(perm)"
    }

    private var bleText: String {
        switch ble.link {
        case .ready: return "đã kết nối \(ble.boardName)"
        case .scanning: return "đang quét"
        case .connecting, .discovering: return "đang kết nối"
        case .authenticating: return "đang xác thực"
        case .wrongPassword: return "sai mật khẩu"
        case .idle: return "chưa kết nối"
        }
    }

    private func row(_ a: String, _ b: String) -> some View {
        HStack(alignment: .top) {
            Text(a)
            Spacer()
            Text(b).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var ble: BLEManager
    @ObservedObject private var dev = DevSettings.shared
    @AppStorage("appTheme") private var appTheme = 0
    @AppStorage("appLang") private var appLang = "vi"
    @AppStorage("boardPassword") private var savedPassword = "0000"
    @AppStorage("avoidCarOnly") private var avoidCarOnly = true
    @AppStorage("avoidHighway") private var avoidHighway = false
    @AppStorage("avoidToll") private var avoidToll = false
    @AppStorage("artLookup") private var artLookup = true
    @State private var newName = ""
    @State private var newPassword = ""
    @State private var vmKey = ""
    @State private var vmSaved = !VietMapKey.value.isEmpty
    @State private var vmStatus = ""
    @State private var vmBusy = false

    private var connected: Bool { ble.link == .ready }

    /// Luu khoa roi hoi thu ca hai dich vu: tim dia diem va tinh duong (Ho Guom -> Van Mieu).
    @MainActor
    private func saveKey() async {
        let typed = vmKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            guard VietMapKey.save(typed) else { vmStatus = L("Không lưu được khóa vào máy."); return }
            vmKey = ""
            vmSaved = true
        }
        vmBusy = true
        defer { vmBusy = false }
        vmStatus = L("Đang kiểm tra...")
        let key = VietMapKey.value
        if case .failure(let f) = await VietMap.search("Hồ Gươm", near: (21.0285, 105.8522), key: key) { vmStatus = L("Tìm địa điểm:") + " " + L(f.text); return }
        switch await VietMap.route(from: (21.0285, 105.8522), heading: nil, to: (21.0277, 105.8355), destination: "", key: key, timeout: 10) {
        case .success(let r): vmStatus = Lf("Khóa dùng được. Đường thử: %@ km.", String(format: "%.1f", r.totalM / 1000))
        case .failure(let f): vmStatus = L("Tính đường:") + " " + L(f.text)
        }
    }

    var body: some View {
        Form {
                Section("Kết nối board") {
                    HStack {
                        Text("Trạng thái")
                        Spacer()
                        Text(statusText).foregroundStyle(connected ? .green : .secondary)
                    }
                    if connected {
                        Button("Ngắt kết nối") { ble.disconnect(forget: false) }
                        Button("Quên board này", role: .destructive) { ble.disconnect(forget: true) }
                    } else if ble.isActivated {
                        Button("Quét và kết nối lại") { ble.startScan() }
                    } else {
                        Button("Cấp quyền Bluetooth") { ble.activate() }
                    }
                    if !ble.info.isEmpty {
                        Text(ble.info).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField("Tên mới (1-20 ký tự không dấu)", text: $newName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Đổi tên thiết bị") {
                        ble.setBoardName(newName.trimmingCharacters(in: .whitespaces))
                    }
                    .disabled(!connected || newName.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Tên thiết bị")
                } footer: {
                    Text("Board sẽ tự khởi động lại và quảng bá tên mới. Cần đang kết nối.")
                }

                Section {
                    SecureField("Mật khẩu mới (4-16 ký tự không dấu)", text: $newPassword)
                    Button("Đổi mật khẩu kết nối") {
                        ble.setBoardPassword(newPassword)
                        newPassword = ""
                    }
                    .disabled(!connected || newPassword.isEmpty)
                    HStack {
                        Text("Mật khẩu app đang dùng")
                        Spacer()
                        SecureField("0000", text: $savedPassword)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                    }
                } header: {
                    Text("Mật khẩu kết nối")
                } footer: {
                    Text("Mặc định 0000. Nếu sửa ô cuối cùng thì lần kết nối sau app dùng mật khẩu đó. Hãy đổi mật khẩu mặc định.")
                }

                Section {
                    Toggle("Giữ màn hình sáng khi dẫn đường", isOn: $dev.keepAwake)
                } header: {
                    Text("Dẫn đường")
                } footer: {
                    Text("Không bắt buộc: bạn có thể thoát app hoặc khóa màn hình, app vẫn chạy nền, nhận GPS (có thanh xanh trên iPhone) và gửi chỉ dẫn tới board. Khi iOS hỏi quyền vị trí, hãy chọn \"Luôn cho phép\".")
                }

                Section {
                    Toggle("Tránh đường cấm xe máy", isOn: $avoidCarOnly)
                    Toggle("Tránh đường cao tốc", isOn: avoidCarOnly ? .constant(true) : $avoidHighway)
                        .disabled(avoidCarOnly)      // duong cho xe may thi khong bao gio vao cao toc
                    Toggle("Tránh trạm thu phí", isOn: $avoidToll)
                } header: {
                    Text("Tuyến đường")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tránh đường cấm xe máy: tính đường theo xe máy thay vì ô tô, không đi cao tốc, đường trên cao và những đường chỉ dành cho ô tô. Đường nào bản đồ chưa ghi cấm thì app không biết, nên vẫn phải để ý biển báo.")
                        Text(avoidCarOnly
                             ? L("Tuyến lấy từ máy chủ chỉ đường của OpenStreetMap (gửi vị trí xe và điểm đến). Khi máy chủ không trả lời, app tạm dùng Apple Maps, báo trên màn hình và tự hỏi lại lúc đang chạy.")
                             : L("Tuyến lấy từ Apple Maps. Khi Apple Maps không trả lời được hoặc bắt quay đầu giữa chuyến, app hỏi thêm máy chủ chỉ đường của OpenStreetMap (gửi vị trí xe và điểm đến)."))
                        Text("Áp dụng cho lần tính đường tiếp theo (chọn lại đích hoặc dừng rồi dẫn đường lại). Nếu không có đường nào tránh được thì app dùng đường thường và báo trên màn hình.")
                    }
                }

                Section {
                    SecureField(vmSaved ? L("Đã lưu khóa. Dán khóa mới để thay") : L("Dán Services key của VIETMAP"), text: $vmKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Lưu và kiểm tra khóa") { Task { await saveKey() } }
                        .disabled(vmBusy || (vmKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vmSaved))
                    if vmSaved {
                        Button("Xóa khóa", role: .destructive) { VietMapKey.save(""); vmSaved = false; vmKey = ""; vmStatus = "" }
                    }
                    if !vmStatus.isEmpty { Text(vmStatus).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Bản đồ VIETMAP")
                } footer: {
                    Text("Có khóa thì app tìm địa điểm và tính đường xe máy bằng VIETMAP (gửi vị trí xe, chữ bạn gõ và điểm đến). Đường chỉ dùng VIETMAP khi đang bật \"Tránh đường cấm xe máy\". VIETMAP lỗi hoặc hết lượt thì app tự dùng lại OpenStreetMap và Apple Maps. Khóa chỉ lưu trong máy này. Đăng ký miễn phí tại maps.vietmap.vn.")
                }

                Section("Giao diện") {
                    Picker("Ngôn ngữ", selection: $appLang) {
                        Text(verbatim: "Tiếng Việt").tag("vi")
                        Text(verbatim: "English").tag("en")
                    }
                    Picker("Giao diện app", selection: $appTheme) {
                        Text("Theo hệ thống").tag(0)
                        Text("Sáng").tag(1)
                        Text("Tối").tag(2)
                    }
                    Picker("Màn hình board", selection: Binding(
                        get: { ble.boardTheme },
                        set: { ble.setBoardTheme($0) })) {
                        Text("Tối").tag(0)
                        Text("Sáng").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!connected)
                    NavigationLink(value: Route.wallpaper) {
                        Label("Ảnh nền màn hình board", systemImage: "photo")
                    }
                }

                Section {
                    Toggle("Cho phép hiện thông báo tin nhắn và cuộc gọi", isOn: Binding(
                        get: { ble.boardNotify },
                        set: { ble.setBoardNotify($0) }))
                        .disabled(!connected)
                } header: {
                    Text("Thông báo trên màn hình board")
                } footer: {
                    Text("Board hiện pop-up tin nhắn (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) và cuộc gọi đến có nút Nghe / Từ chối. Để iPhone cho phép: Cài đặt → Bluetooth → bấm (i) cạnh tên board → bật \"Chia sẻ thông báo hệ thống\". Cần ghép đôi Bluetooth với board (iPhone sẽ hỏi lần đầu).")
                }

                Section {
                    Toggle("Tự tìm ảnh bìa nhạc cho board", isOn: $artLookup)
                } header: {
                    Text("Ảnh bìa nhạc")
                } footer: {
                    Text("iPhone không đưa ảnh bìa của app nhạc cho board được, nên app lấy tên bài và nghệ sĩ từ board, tìm ảnh trên iTunes (Apple) hoặc Deezer rồi gửi xuống. Tên bài và nghệ sĩ được gửi tới các dịch vụ đó. Cần mở app TTS Dash (chạy nền được) và có mạng; không tìm thấy thì board giữ hình vòng tròn.")
                }

                Section("Thông tin") {
                    HStack {
                        Text("Phiên bản")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bản đồ trên màn hình board")
                        Text(verbatim: MapTileStore.attribution).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: artLookup) { _, on in
                if on { ble.refreshNowPlaying() }
            }
    }

    private var statusText: String {
        switch ble.link {
        case .ready: return Lf("Đã kết nối %@", ble.boardName)
        case .scanning: return L("Đang quét")
        case .connecting, .discovering: return L("Đang kết nối")
        case .authenticating: return L("Đang xác thực")
        case .wrongPassword: return L("Sai mật khẩu")
        case .idle: return L("Chưa kết nối")
        }
    }
}

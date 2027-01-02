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
    @State private var vmTile = ""
    @State private var vmCode = ""
    @State private var vmServer = VietMapKey.server
    @State private var vmTick = 0                       // doi khoa trong Keychain: ve lai muc VIETMAP
    @State private var vmStatus = ""
    @State private var vmBusy = false

    private var connected: Bool { ble.link == .ready }

    /// Luu khoa roi hoi thu: tim dia diem, tinh duong (Ho Guom -> Van Mieu), ban do.
    @MainActor
    private func saveKey() async {
        for (slot, typed) in [(VietMapKey.Slot.services, vmKey), (.tiles, vmTile)] where !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard VietMapKey.save(slot, typed) else { vmStatus = L("Không lưu được khóa vào máy."); return }
        }
        vmKey = ""
        vmTile = ""
        await check()
    }
    /// Doi ma kich hoat lay the phien roi hoi thu.
    @MainActor
    private func activate() async {
        vmBusy = true
        vmStatus = L("Đang kiểm tra...")
        if VietMapKey.builtInServer.isEmpty, !vmServer.trimmingCharacters(in: .whitespaces).isEmpty {
            var u = vmServer.trimmingCharacters(in: .whitespaces)
            if !u.hasPrefix("https://") { u = "https://" + u.replacingOccurrences(of: "http://", with: "") }
            while u.hasSuffix("/") { u.removeLast() }
            VietMapKey.save(.server, u)
            vmServer = u
        }
        let r = await VietMap.activate(base: VietMapKey.server, code: VietMap.tidyCode(vmCode), device: VietMapKey.device)
        vmBusy = false
        switch r {
        case .success(let a):
            guard VietMapKey.save(.token, a.token) else { vmStatus = L("Không lưu được khóa vào máy."); return }
            VietMapKey.save(.until, a.until)
            vmCode = ""
            await check()
        case .failure(let f): vmStatus = L(f.text)
        }
    }
    @MainActor
    private func check() async {
        vmTick += 1
        vmBusy = true
        defer { vmBusy = false; vmTick += 1 }
        vmStatus = L("Đang kiểm tra...")
        var said: [String] = []
        if let access = VietMapKey.access {
            if case .failure(let f) = await VietMap.search("Hồ Gươm", near: (21.0285, 105.8522), access: access) { vmStatus = L("Tìm địa điểm:") + " " + L(f.text); return }
            switch await VietMap.route(from: (21.0285, 105.8522), heading: nil, to: (21.0277, 105.8355), destination: "", access: access, timeout: 10) {
            case .success(let r): said.append(Lf("Tìm đường dùng được (đường thử %@ km).", String(format: "%.1f", r.totalM / 1000)))
            case .failure(let f): vmStatus = L("Tính đường:") + " " + L(f.text); return
            }
        }
        if VietMapKey.tileSource.id != MapTileStore.Source.openFreeMap.id {
            let c = await MapTileStore.probe(VietMapKey.tileSource)
            said.append(c > 0 ? Lf("Bản đồ dùng được (%lld nét).", c) : Lf("Bản đồ chưa dùng được (mã %lld), board dùng bản đồ cũ.", -c))
        }
        vmStatus = said.joined(separator: "\n")
    }
    private func forget(_ slots: [VietMapKey.Slot]) { slots.forEach { VietMapKey.save($0, "") }; vmStatus = ""; vmTick += 1 }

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
                    let _ = vmTick
                    if !VietMapKey.get(.token).isEmpty {
                        HStack {
                            Text("Đã kích hoạt")
                            Spacer()
                            Text(VietMapKey.get(.until).isEmpty ? "✓" : Lf("đến %@", VietMapKey.get(.until))).foregroundStyle(.secondary)
                        }
                        Button("Kiểm tra lại") { Task { await check() } }.disabled(vmBusy)
                        Button("Gỡ kích hoạt khỏi máy này", role: .destructive) { forget([.token, .until]) }
                    } else {
                        if VietMapKey.builtInServer.isEmpty {
                            TextField("Địa chỉ máy chủ TTS Dash", text: $vmServer)
                                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        TextField("Mã kích hoạt (TTSD-XXXX-XXXX-XXXX)", text: $vmCode)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        Button("Kích hoạt") { Task { await activate() } }
                            .disabled(vmBusy || vmCode.count < 12 || (VietMapKey.builtInServer.isEmpty && vmServer.isEmpty))
                        DisclosureGroup("Dùng khóa VIETMAP riêng") {
                            SecureField(VietMapKey.get(.services).isEmpty ? L("Dán Services key (tìm đường)") : L("Đã lưu Services key. Dán khóa mới để thay"), text: $vmKey)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            SecureField(VietMapKey.get(.tiles).isEmpty ? L("Dán Tilemap key (bản đồ)") : L("Đã lưu Tilemap key. Dán khóa mới để thay"), text: $vmTile)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button("Lưu và kiểm tra khóa") { Task { await saveKey() } }
                                .disabled(vmBusy || (vmKey.isEmpty && vmTile.isEmpty && VietMapKey.get(.services).isEmpty && VietMapKey.get(.tiles).isEmpty))
                            if !VietMapKey.get(.services).isEmpty || !VietMapKey.get(.tiles).isEmpty {
                                Button("Xóa khóa", role: .destructive) { forget([.services, .tiles]) }
                            }
                        }
                    }
                    if !vmStatus.isEmpty { Text(vmStatus).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Bản đồ VIETMAP")
                } footer: {
                    Text("Kích hoạt xong thì app tìm địa điểm, tính đường xe máy và vẽ bản đồ trên board bằng VIETMAP (gửi vị trí xe, chữ bạn gõ và điểm đến). Đường chỉ dùng VIETMAP khi đang bật \"Tránh đường cấm xe máy\". VIETMAP lỗi hoặc hết lượt thì app tự dùng lại OpenStreetMap và Apple Maps.")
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
                        Text(verbatim: VietMapKey.tileSource.name == "VIETMAP" ? "© VIETMAP" : MapTileStore.attribution).font(.caption).foregroundStyle(.secondary)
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

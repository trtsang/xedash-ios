import SwiftUI

/// Man hinh "Tin nhan & nhac": nhac (AMS), tin nhan / cuoc goi (ANCS) di thang tu iPhone sang board bang Bluetooth, KHONG qua app.
/// Cho biet dang ket o buoc nao (board bao co trang thai, firmware v0.20+), cach go, va cai dat thong bao / anh bia (loai thong bao, thoi gian hien, an noi dung: firmware v0.21+).
struct MusicMessagesView: View {
    @AppStorage("appLang") private var appLang = "vi"   // doc de giao dien dung lai khi doi ngon ngu
    @AppStorage("artLookup") private var artLookup = true
    @EnvironmentObject var ble: BLEManager
    @State private var repairSent = false
    @State private var testSent = false
    @State private var secsDraft = 7                    // gia tri dang keo; chi gui xuong board sau khi dung tay 0,5 giay
    @State private var secsTask: Task<Void, Never>?

    private enum Mark { case ok, wait, bad, off }

    private var flags: BoardFlags { ble.boardFlags }

    var body: some View {
        List {
            Section {
                Text("Nhạc, tin nhắn và cuộc gọi đi thẳng từ iPhone sang board bằng Bluetooth, không đi qua app. Ở đây bạn xem đang kẹt ở bước nào, chọn loại thông báo hiện trên board và bật tắt ảnh bìa nhạc.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if ble.link != .ready {
                notConnectedSection
            } else {
                if ble.flagsKnown {
                    statusSection
                    nowPlayingSection
                } else {
                    oldFirmwareSection
                }
                notifySettingsSection
            }
            artSection
            if ble.link == .ready && ble.flagsKnown {
                actionSection
            }
            helpSection
        }
        .navigationTitle("Tin nhắn & nhạc")
        .navigationBarTitleDisplayMode(.inline)
        .task { await pollStatus() }
        .onAppear { secsDraft = ble.boardNotifySecs }
        .onChange(of: ble.notifySettingsKnown) { _, known in
            if known { secsDraft = ble.boardNotifySecs }
        }
        .onChange(of: artLookup) { _, on in
            if on { ble.refreshNowPlaying() }
        }
    }

    /// Doc lai trang thai vai giay mot lan khi man hinh dang mo (phong khi thong bao tu board bi lo).
    @MainActor
    private func pollStatus() async {
        while !Task.isCancelled {
            ble.refreshStatus()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    // MARK: Cac khoi

    private var notConnectedSection: some View {
        Section("Trạng thái") {
            row(.bad, L("Kết nối với board"), L("Chưa kết nối. Hãy nối app với board trước, sau đó quay lại đây."))
            NavigationLink(value: Route.connect) {
                Text("Kết nối board")
            }
        }
    }

    private var oldFirmwareSection: some View {
        Section("Trạng thái") {
            row(.ok, L("Kết nối với board"), Lf("Đã kết nối %@", ble.boardName))
            row(.wait, L("Board dùng firmware cũ"),
                L("Board chưa báo trạng thái nhạc / tin nhắn (cần firmware v0.20 trở lên). Nạp firmware mới bằng CAP_NHAT_NHANH.bat rồi kết nối lại. Nhạc và tin nhắn vẫn có thể chạy mà không cần màn hình này."))
        }
    }

    private var statusSection: some View {
        Section("Trạng thái") {
            row(.ok, L("Kết nối với board"), Lf("Đã kết nối %@", ble.boardName))
            pairRow
            musicRow
            messageRow
        }
    }

    /// Bai dang phat (board bao ten bai khi co nhac chay).
    @ViewBuilder
    private var nowPlayingSection: some View {
        if let np = ble.nowPlaying, !(np.title.isEmpty && np.artist.isEmpty) {
            Section("Đang phát") {
                VStack(alignment: .leading, spacing: 3) {
                    Text(np.title.isEmpty ? L("(không rõ tên bài)") : np.title)
                        .font(.headline)
                    if !np.artist.isEmpty {
                        Text(np.artist)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(np.playing ? L("Đang phát") : L("Tạm dừng"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func maskBinding(_ bit: Int) -> Binding<Bool> {
        Binding(
            get: { ble.boardNotifyMask & bit != 0 },
            set: { on in ble.setBoardNotifyMask(on ? (ble.boardNotifyMask | bit) : (ble.boardNotifyMask & ~bit)) })
    }

    /// Cai dat thong bao luu ngay tren board (mat dien van nho).
    private var notifySettingsSection: some View {
        Section {
            Toggle("Hiện thông báo trên board", isOn: Binding(
                get: { ble.boardNotify },
                set: { ble.setBoardNotify($0) }))
            if ble.notifySettingsKnown {
                Toggle("Tin nhắn (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber...)", isOn: maskBinding(1))
                    .disabled(!ble.boardNotify)
                Toggle("Cuộc gọi đến (có nút Nghe / Từ chối)", isOn: maskBinding(2))
                    .disabled(!ble.boardNotify)
                Toggle("Cuộc gọi nhỡ", isOn: maskBinding(4))
                    .disabled(!ble.boardNotify)
                Stepper(value: $secsDraft, in: 3...20) {
                    Text(Lf("Hiện thông báo %lld giây", secsDraft))
                }
                .disabled(!ble.boardNotify)
                .onChange(of: secsDraft) { _, v in
                    secsTask?.cancel()
                    secsTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        if !Task.isCancelled { ble.setBoardNotifySecs(v) }
                    }
                }
                Toggle("Ẩn nội dung tin nhắn (chỉ hiện người gửi)", isOn: Binding(
                    get: { ble.boardHideBody },
                    set: { ble.setBoardHideBody($0) }))
                    .disabled(!ble.boardNotify)
                Button {
                    ble.sendTestNotification()
                    testSent = true
                } label: {
                    Label(L("Gửi thông báo thử lên board"), systemImage: "paperplane")
                }
                .disabled(!ble.boardNotify)
                if testSent {
                    Text(L("Board sẽ hiện thông báo thử theo đúng cài đặt ở trên. Thông báo thử là tin nhắn nên sẽ không hiện nếu bạn đã tắt mục Tin nhắn."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Thông báo trên màn hình board")
        } footer: {
            if ble.notifySettingsKnown {
                Text("Các cài đặt này lưu trên board, mất điện vẫn nhớ. Thông báo chỉ hiện với các app nhắn tin và cuộc gọi; quảng cáo, like, nhắc nhở... bị lọc bỏ để không làm rối mắt khi đang lái.")
            } else {
                Text("Cần firmware v0.21 trở lên để chọn loại thông báo, thời gian hiện và ẩn nội dung tin nhắn. Hiện chỉ bật / tắt được tất cả. Nạp firmware mới bằng CAP_NHAT_NHANH.bat.")
            }
        }
    }

    private var artSection: some View {
        Section {
            Toggle("Tự tìm ảnh bìa nhạc cho board", isOn: $artLookup)
        } header: {
            Text("Ảnh bìa nhạc")
        } footer: {
            Text("iPhone không đưa ảnh bìa của app nhạc cho board được, nên app lấy tên bài và nghệ sĩ từ board, tìm ảnh trên iTunes (Apple) hoặc Deezer rồi gửi xuống. Tên bài và nghệ sĩ được gửi tới các dịch vụ đó. Cần mở app TTS Dash (chạy nền được) và có mạng; không tìm thấy thì board giữ hình vòng tròn.")
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                ble.requestRepair()
                repairSent = true
            } label: {
                Label(L("Ghép đôi lại / thử nối nhạc lại"), systemImage: "arrow.triangle.2.circlepath")
            }
            if repairSent {
                Text("Đã gửi yêu cầu. Nếu iPhone hiện hộp thoại ghép đôi, hãy bấm Ghép đôi.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("Dùng khi nhạc hoặc tin nhắn không lên dù đã kết nối. Nếu trước đó bạn đã bấm \"Quên thiết bị này\" trong Cài đặt iPhone thì iPhone sẽ hỏi ghép đôi lại.")
        }
    }

    private var helpSection: some View {
        Section {
            DisclosureGroup("Hướng dẫn từng bước") {
                VStack(alignment: .leading, spacing: 10) {
                    helpLine("1", "Nối app với board (màn hình chính báo \"Đã kết nối\").")
                    helpLine("2", "Khi iPhone hiện \"Yêu cầu ghép đôi Bluetooth\", bấm Ghép đôi.")
                    helpLine("3", "Cài đặt → Bluetooth → bấm (i) cạnh tên board → bật \"Chia sẻ thông báo hệ thống\" (để có tin nhắn và cuộc gọi).")
                    helpLine("4", "Mở app nhạc (SoundCloud, Spotify, Apple Music...) và phát một bài. Tên bài sẽ hiện ở tab NHẠC trên board.")
                    helpLine("5", "Vẫn không được: Cài đặt → Bluetooth → (i) cạnh tên board → Quên thiết bị này, rồi quay lại đây bấm \"Ghép đôi lại / thử nối nhạc lại\".")
                }
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: Tung dong trang thai

    @ViewBuilder
    private var pairRow: some View {
        if flags.encrypted {
            row(.ok, L("Ghép đôi Bluetooth"), L("Liên kết đã được ghép đôi và mã hóa."))
        } else if flags.encFailed {
            row(.bad, L("Ghép đôi Bluetooth"),
                L("Ghép đôi thất bại. Vào Cài đặt iPhone → Bluetooth → bấm (i) cạnh tên board → Quên thiết bị này, rồi quay lại đây bấm nút bên dưới và chọn Ghép đôi khi iPhone hỏi."))
        } else if flags.secStarted {
            row(.wait, L("Ghép đôi Bluetooth"),
                L("Đang ghép đôi. Nếu iPhone hiện hộp thoại \"Yêu cầu ghép đôi Bluetooth\" thì bấm Ghép đôi."))
        } else {
            row(.wait, L("Ghép đôi Bluetooth"), L("Board chưa yêu cầu ghép đôi. Bấm nút bên dưới."))
        }
    }

    @ViewBuilder
    private var musicRow: some View {
        if flags.amsReady {
            row(.ok, L("Điều khiển nhạc"),
                flags.musicActive ? L("Sẵn sàng, board đã nhận thông tin bài đang phát.")
                                  : L("Sẵn sàng. Mở app nhạc (SoundCloud, Spotify, Apple Music...) và phát một bài."))
        } else if flags.encrypted {
            row(.wait, L("Điều khiển nhạc"),
                L("Đang nối dịch vụ nhạc của iPhone, board tự thử lại vài lần. Nếu quá 1 phút vẫn chưa được, bấm nút bên dưới."))
        } else {
            row(.off, L("Điều khiển nhạc"), L("Chờ ghép đôi xong."))
        }
    }

    @ViewBuilder
    private var messageRow: some View {
        if flags.ancsReady {
            row(.ok, L("Tin nhắn & cuộc gọi"), L("Sẵn sàng. Tin nhắn và cuộc gọi đến sẽ hiện trên board."))
        } else if flags.encrypted && !ble.ancsAuthorized {
            row(.wait, L("Tin nhắn & cuộc gọi"),
                L("Chưa nối được dịch vụ thông báo của iPhone. Có thể iPhone chưa cho chia sẻ: Cài đặt → Bluetooth → bấm (i) cạnh tên board → bật \"Chia sẻ thông báo hệ thống\"."))
        } else if flags.encrypted {
            row(.wait, L("Tin nhắn & cuộc gọi"), L("Đang nối dịch vụ thông báo của iPhone..."))
        } else {
            row(.off, L("Tin nhắn & cuộc gọi"), L("Chờ ghép đôi xong."))
        }
    }

    // MARK: Thanh phan

    private func row(_ mark: Mark, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon(mark))
                .font(.title3)
                .foregroundStyle(color(mark))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func helpLine(_ n: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(n + ".").font(.footnote.bold()).frame(width: 16, alignment: .trailing)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ m: Mark) -> String {
        switch m {
        case .ok: return "checkmark.circle.fill"
        case .wait: return "clock.fill"
        case .bad: return "xmark.octagon.fill"
        case .off: return "minus.circle"
        }
    }

    private func color(_ m: Mark) -> Color {
        switch m {
        case .ok: return .green
        case .wait: return .orange
        case .bad: return .red
        case .off: return .gray
        }
    }
}

import CoreBluetooth
import Foundation

enum BLEID {
    static let service = CBUUID(string: "7D5E0001-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let nav = CBUUID(string: "7D5E0002-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let config = CBUUID(string: "7D5E0003-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let event = CBUUID(string: "7D5E0004-6B1C-4C1E-9A52-3F1B2F9C0A10")    // app -> board: su kien (gio 0x20...), dung chung voi app Android
    static let action = CBUUID(string: "7D5E0005-6B1C-4C1E-9A52-3F1B2F9C0A10")   // board -> app (notify): ten bai dang phat, ket qua nhan anh bia
    static let art = CBUUID(string: "7D5E0006-6B1C-4C1E-9A52-3F1B2F9C0A10")      // app -> board: anh bia JPEG
}

struct FoundBoard: Identifiable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral
    /// iOS dang giu ket noi voi board nay (board da ket noi thi khong quang ba nua nen quet khong thay): lay tu retrieveConnectedPeripherals.
    var viaSystem = false
}

/// Co trang thai nhac / tin nhan do board bao (firmware v0.20+): doc CONFIG byte thu 4 hoac ACTION 0x06.
/// Nhac (AMS), tin nhan / cuoc goi (ANCS) di thang iPhone <-> board bang Bluetooth, khong qua app; app chi doc co de chi cho nguoi dung dang ket o buoc nao.
struct BoardFlags: Equatable {
    var raw: UInt8 = 0
    var encrypted: Bool { raw & 0x01 != 0 }     // lien ket da ma hoa (da ghep doi)
    var bonded: Bool { raw & 0x02 != 0 }        // board nho khoa ghep doi cua iPhone nay
    var amsReady: Bool { raw & 0x04 != 0 }      // da noi dich vu dieu khien nhac cua iPhone
    var ancsReady: Bool { raw & 0x08 != 0 }     // da noi dich vu thong bao (tin nhan / cuoc goi)
    var musicActive: Bool { raw & 0x10 != 0 }   // board da nhan thong tin bai dang phat
    var encFailed: Bool { raw & 0x20 != 0 }     // lan ma hoa gan nhat that bai
    var secStarted: Bool { raw & 0x40 != 0 }    // board da yeu cau ma hoa / ghep doi trong phien nay
}

/// Trang thai anh nen do board bao (firmware v0.26+, ACTION 0x07). known = false: chua nhan duoc (chua ket noi hoac firmware cu).
struct WallState: Equatable {
    var known = false
    var supported = false      // board co vung nho "wall" (da nap day du bang USB voi bang phan vung moi)
    var hasImage = false       // board dang luu 1 anh nen
    var busy = false           // board dang nhan / luu anh
    var dim = 50               // do toi 0...90 (%)
    var maxJpeg = 126_976      // JPEG toi da (byte)
    var bytes = 0              // dung luong anh dang luu tren board (byte)
}

/// Tien trinh gui / xoa anh nen.
enum WallUpload: Equatable {
    case idle
    case sending(Double)       // 0...1: phan da giao cho Bluetooth
    case saving                // da gui xong, board dang giai ma va luu vao flash
    case done                  // board bao da luu va dang hien
    case removed               // board bao da xoa anh nen
    case failed(String)
}

/// Ket noi Bluetooth toi board TTS Dash: quet, ket noi, xac thuc mat khau, gui goi chi duong va cau hinh.
final class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Link: Equatable {
        case idle, scanning, connecting, discovering, authenticating, ready, wrongPassword
    }

    @Published var authorization: CBManagerAuthorization = CBManager.authorization
    @Published var radio: CBManagerState = .unknown
    @Published var link: Link = .idle
    @Published var found: [FoundBoard] = []
    @Published var boardName = ""
    @Published var boardTheme = 0      // 0 toi, 1 sang
    @Published var boardNotify = true
    /// Cai dat thong bao tren board (firmware v0.21+, bao qua 3 byte cuoi cua doc cau hinh): loai thong bao (bit0 tin nhan, bit1 cuoc goi den,
    /// bit2 cuoc goi nho), so giay the hien, an noi dung tin nhan. notifySettingsKnown = false: board dung firmware cu hoac chua doc duoc.
    @Published var boardNotifyMask = 7
    @Published var boardNotifySecs = 7
    @Published var boardHideBody = false
    @Published var notifySettingsKnown = false
    /// Bai dang phat do board bao (de man hinh "Tin nhan & nhac" hien); nil khi chua co / da ngat ket noi.
    @Published var nowPlaying: NowPlaying?
    /// Thoi diem app vua ghi cai dat thong bao xuong board: ngay sau do bo qua gia tri doc ve (co the la ban cu dang bay tren duong) de nut gat khong nhay lai.
    private var notifyWriteAt = Date.distantPast
    @Published var info = ""
    /// Buoc ket noi dang chay (hien tren man hinh chinh / man hinh ket noi de biet dang ket o dau).
    @Published var step = ""
    /// Co trang thai nhac / tin nhan board bao. flagsKnown = false: chua doc duoc (chua ket noi) hoac board dung firmware cu (< v0.20).
    @Published var boardFlags = BoardFlags()
    @Published var flagsKnown = false
    /// iPhone da cho board nhan thong bao he thong chua (Cai dat > Bluetooth > (i) > "Chia se thong bao he thong"). Chi co nghia sau khi da ghep doi.
    @Published var ancsAuthorized = false
    /// Anh nen man hinh board (firmware v0.26+): trang thai do board bao + tien trinh gui.
    @Published var wall = WallState()
    @Published var wallUpload: WallUpload = .idle

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var navChar: CBCharacteristic?
    private var cfgChar: CBCharacteristic?
    private var actChar: CBCharacteristic?
    private var artChar: CBCharacteristic?
    private var evtChar: CBCharacteristic?
    private var wantConnected = false
    private var pendingCmd: UInt8 = 0
    private var pendingPassword: String?

    /// Dong ho canh gac: moi buoc bat tay (kham pha dich vu, dac tinh, xac thuc) phai xong trong vai chuc giay, neu khong thi ngat va noi lai.
    private var watchdog: DispatchWorkItem?
    private var handshakeTries = 0
    private var scanPoll: Timer?
    private var timeTimer: Timer?

    private let lastBoardKey = "lastBoardID"
    private let lastBoardNameKey = "lastBoardName"

    /// Phien ban giao thuc ban do board bao qua ACTION 0x05: 1 = cu (gui duong nhanh moi khung), 2 = tap duong nhanh thua o he truc neo,
    /// 3 = board tu giu ca tuyen + ban do va tu dan duong (firmware v0.31+), app chi gui vi tri.
    /// 0 = chua biet (chua noi, hoac vua noi xong va board chua kip bao). Firmware rat cu khong bao gi: sau 3 giay coi la 1.
    private(set) var boardProto = 0
    /// Giao thuc 3: Navigator cung cap goi ke tiep moi khi Bluetooth con cho trong (tham so = so byte toi da), nho vay vi tri moi nhat
    /// khong bao gio phai xep hang sau ban do.
    var navPull: ((Int) -> Data?)?
    /// Board vua bao phien ban giao thuc / tra loi goi giao thuc 3 (loai, ma, ket qua, chi tiet) / mat ket noi.
    var onProto: ((Int) -> Void)?
    var onNavAck: ((UInt8, UInt8, UInt8, UInt8) -> Void)?
    var onNavLinkLost: (() -> Void)?
    /// Tang 1 moi lan hang doi Bluetooth bi bo bot (nghen / mat ket noi). Giao thuc 2 chi gui tap duong nhanh thua, goi cua tap co the
    /// nam trong so bi bo -> Navigator thay so nay doi thi gui lai tap.
    private(set) var dropEpoch = 0
    /// Board bao bai dang phat (de app tim anh bia) / bao ket qua nhan anh bia. Chay tren luong chinh.
    var onNowPlaying: ((NowPlaying) -> Void)?
    var onArtAck: ((UInt32, UInt8) -> Void)?
    /// Mat ket noi / tat Bluetooth / doi board: phien ket noi cu ket thuc.
    var onSessionEnded: (() -> Void)?

    var password: String {
        UserDefaults.standard.string(forKey: "boardPassword") ?? "0000"
    }

    // MARK: Khoi tao

    /// Tao CBCentralManager. Lan dau se hien hop thoai xin quyen Bluetooth.
    func activate() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    var isActivated: Bool { central != nil }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        radio = central.state
        authorization = CBManager.authorization
        if central.state == .poweredOn {
            if link == .idle { autoConnectOrScan() }
        } else {
            stopTimers()
            link = .idle
            step = ""
            endSession()
        }
    }

    // MARK: Quet / ket noi

    func autoConnectOrScan() {
        guard let central = central, central.state == .poweredOn else { return }
        if let s = UserDefaults.standard.string(forKey: lastBoardKey), let id = UUID(uuidString: s),
           let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            AppLog.shared.add("BLE", "nối lại board đã lưu")
            connect(p)
            return
        }
        // Chua nho board nao (vd. app vua cai moi): neu iPhone dang giu ket noi voi board (board khong quang ba nua) thi noi thang.
        let linked = systemConnectedBoards()
        if linked.count == 1, let p = linked.first {
            AppLog.shared.add("BLE", "iPhone đang giữ kết nối với board (không quảng bá) → nối thẳng")
            connect(p)
            return
        }
        startScan()
    }

    func startScan() {
        guard let central = central, central.state == .poweredOn else { return }
        cancelPendingConnection()
        found = []
        link = .scanning
        info = ""
        step = ""
        disarmWatchdog()
        adoptSystemConnected()
        if link == .scanning {   // adoptSystemConnected co the da chuyen sang noi thang
            central.scanForPeripherals(withServices: [BLEID.service], options: nil)
            startScanPoll()
        }
    }

    /// Board dang ket noi voi iPhone o muc he thong (iOS / app khac giu) KHONG quang ba nua nen scanForPeripherals khong thay.
    /// Phai hoi iOS danh sach thiet bi dang ket noi co dich vu cua board roi noi vao.
    /// iOS chi tra ve thiet bi theo dich vu no DA kham pha. Board ghep doi o muc he thong thuong chua tung kham pha dich vu rieng cua TTS Dash
    /// (chi co dich vu chung 1800 / 1801 / 180A) nen hoi them theo dich vu chung roi loc: dung id da luu, ten da luu, hoac ten bat dau bang "tts".
    private func systemConnectedBoards() -> [CBPeripheral] {
        guard let central = central else { return [] }
        var out: [CBPeripheral] = []
        func add(_ p: CBPeripheral) {
            if !out.contains(where: { $0.identifier == p.identifier }) { out.append(p) }
        }
        central.retrieveConnectedPeripherals(withServices: [BLEID.service]).forEach(add)
        let ud = UserDefaults.standard
        let savedID = ud.string(forKey: lastBoardKey)
        let savedName = ud.string(forKey: lastBoardNameKey)?.lowercased()
        let generic = [CBUUID(string: "1800"), CBUUID(string: "1801"), CBUUID(string: "180A")]
        for p in central.retrieveConnectedPeripherals(withServices: generic) {
            let n = (p.name ?? "").lowercased()
            if p.identifier.uuidString == savedID || n.hasPrefix("tts") || (savedName != nil && !n.isEmpty && n == savedName) {
                add(p)
            }
        }
        return out
    }

    /// Dua board iOS dang giu vao danh sach; neu chi co dung 1 board thi noi luon.
    private func adoptSystemConnected() {
        for p in systemConnectedBoards() {
            let item = FoundBoard(id: p.identifier, name: p.name ?? "TTS Dash", rssi: 0, peripheral: p, viaSystem: true)
            if let i = found.firstIndex(where: { $0.id == item.id }) {
                found[i] = item
            } else {
                found.append(item)
            }
        }
        if link == .scanning, found.count == 1, found[0].viaSystem {
            AppLog.shared.add("BLE", "iPhone đang giữ kết nối với board (không quảng bá) → nối thẳng")
            connect(found[0].peripheral)
        }
    }

    /// Khi dang quet: cu 2 giay hoi lai xem iOS co vua giu ket noi voi board khong (board vua ket noi he thong thi het quang ba).
    private func startScanPoll() {
        scanPoll?.invalidate()
        scanPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self = self, self.link == .scanning else {
                t.invalidate()
                return
            }
            self.adoptSystemConnected()
        }
    }

    /// Bo lenh noi dang cho (board chua xuat hien) truoc khi quet / chon board khac, de lenh cu khong noi bat ngo sau do.
    private func cancelPendingConnection() {
        guard let p = peripheral, p.state != .connected else { return }
        wantConnected = false
        central?.cancelPeripheralConnection(p)
        peripheral = nil
    }

    /// Bao iOS biet board can ANCS khi noi: iOS tu chu dong ghep doi (ma hoa lien ket) va xin quyen "Chia se thong bao he thong",
    /// khong phai cho board yeu cau. Bat mac dinh; tat duoc trong Dev mode neu gap loi ghep doi.
    private var connectOptions: [String: Any]? {
        DevSettings.shared.requireANCS ? [CBConnectPeripheralOptionRequiresANCS: true] : nil
    }

    func connect(_ p: CBPeripheral) {
        guard let central = central else { return }
        central.stopScan()
        scanPoll?.invalidate()
        scanPoll = nil
        if let old = peripheral, old !== p { central.cancelPeripheralConnection(old) }
        peripheral = p
        p.delegate = self
        wantConnected = true
        link = .connecting
        info = ""
        step = L("Đang nối tới board")
        central.connect(p, options: connectOptions)
        // Board da ket noi he thong: iOS co the khong goi didConnect (khong co ket noi moi) -> tu chay buoc tiep sau 0.7 giay
        if p.state == .connected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self = self, let cur = self.peripheral, cur === p, self.link == .connecting, p.state == .connected else { return }
                AppLog.shared.add("BLE", "iOS giữ sẵn kết nối, không báo didConnect → tự chạy bước tiếp")
                self.centralManager(central, didConnect: p)
            }
        }
    }

    /// Lam lai tu dau (nut "Huy va thu lai"): quen board da luu (id cu co the khong con khop) roi quet lai, ke ca board iOS dang giu ket noi.
    func reconnect() {
        AppLog.shared.add("BLE", "người dùng bấm thử lại: quên board đã lưu và quét lại từ đầu")
        disconnect(forget: true)
        handshakeTries = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self, self.link == .idle else { return }
            self.startScan()
        }
    }

    func disconnect(forget: Bool) {
        wantConnected = false
        stopTimers()
        if forget { UserDefaults.standard.removeObject(forKey: lastBoardKey) }
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        navChar = nil
        cfgChar = nil
        actChar = nil
        artChar = nil
        evtChar = nil
        resetFlags()
        endSession()
        link = .idle
        step = ""
        boardName = ""
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? "TTS Dash"
        let item = FoundBoard(id: peripheral.identifier, name: name, rssi: RSSI.intValue, peripheral: peripheral)
        if let i = found.firstIndex(where: { $0.id == item.id }) {
            found[i] = item
        } else {
            found.append(item)
        }
        if let s = UserDefaults.standard.string(forKey: lastBoardKey), s == peripheral.identifier.uuidString,
           link == .scanning {
            connect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else {
            central.cancelPeripheralConnection(peripheral)   // lenh noi cu cua board khac: bo
            return
        }
        guard link == .connecting else { return }   // da xu ly roi (iOS bao 2 lan / tu chay buoc tiep)
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: lastBoardKey)
        boardName = peripheral.name ?? "TTS Dash"
        if let n = peripheral.name, !n.isEmpty { UserDefaults.standard.set(n, forKey: lastBoardNameKey) }
        boardProto = 0
        resetFlags()
        ancsAuthorized = peripheral.ancsAuthorized
        AppLog.shared.add("BLE", "đã kết nối \(boardName) (\(RunState.background ? "chạy nền" : "đang mở"))")
        link = .discovering
        step = L("Khám phá dịch vụ (1/3)")
        armWatchdog(12)
        peripheral.discoverServices([BLEID.service])
    }

    /// iPhone doi quyen "Chia se thong bao he thong" cho board (iOS 13+; chi bao khi noi bang tuy chon RequiresANCS).
    func centralManager(_ central: CBCentralManager, didUpdateANCSAuthorizationFor peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        ancsAuthorized = peripheral.ancsAuthorized
        AppLog.shared.add("BLE", "iPhone \(peripheral.ancsAuthorized ? "ĐÃ cho" : "chưa cho") board nhận thông báo hệ thống")
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        AppLog.shared.add("BLE", "kết nối thất bại (\(RunState.background ? "chạy nền" : "đang mở")): \(error?.localizedDescription ?? "không rõ")")
        info = Lf("Không kết nối được: %@", error?.localizedDescription ?? L("lỗi không rõ"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.retryIfWanted() }   // khong thu lien tuc
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        resetFlags()
        AppLog.shared.add("BLE", "MẤT KẾT NỐI board (\(RunState.background ? "chạy nền" : "đang mở")): \(error?.localizedDescription ?? "không có lỗi")")
        disarmWatchdog()
        stopTimeSync()
        navChar = nil
        cfgChar = nil
        actChar = nil
        artChar = nil
        evtChar = nil
        endSession()
        retryIfWanted()
    }

    /// Bo hang doi anh bia + bao cho bo tim anh de quen phien cu (board moi ket noi lai se bao lai bai dang phat).
    private func endSession() {
        boardProto = 0
        pending.removeAll()
        onNavLinkLost?()
        artQueue.removeAll()
        wallAbort(L("Mất kết nối với board."))
        onSessionEnded?()
    }

    private func retryIfWanted() {
        if wantConnected, let p = peripheral, let central = central, central.state == .poweredOn {
            link = .connecting
            step = L("Đang nối tới board")
            central.connect(p, options: connectOptions)   // iOS giu lenh nay cho den khi board xuat hien lai
        } else if link != .scanning {
            link = .idle
            step = ""
        }
    }

    // MARK: Canh gac bat tay (kham pha dich vu -> dac tinh -> xac thuc)

    private func armWatchdog(_ seconds: Double) {
        watchdog?.cancel()
        let step = self.step
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.wantConnected, self.peripheral != nil else { return }
            guard self.link == .discovering || self.link == .authenticating else { return }
            self.failHandshake("quá \(Int(seconds)) giây không có phản hồi ở bước: \(step)")
        }
        watchdog = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func disarmWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    private func stopTimers() {
        disarmWatchdog()
        scanPoll?.invalidate()
        scanPoll = nil
        stopTimeSync()
    }

    /// Bat tay do dang: ghi log, ngat ket noi de didDisconnect noi lai tu dau. Qua 3 lan thi dung va bao nguoi dung cach go.
    private func failHandshake(_ why: String) {
        disarmWatchdog()
        guard wantConnected, let p = peripheral, let central = central else { return }
        handshakeTries += 1
        AppLog.shared.add("BLE", "bắt tay dở dang: \(why) (lần \(handshakeTries))")
        if handshakeTries >= 3 {
            let reason = why
            disconnect(forget: false)
            handshakeTries = 0
            info = Lf("Kết nối bị kẹt (%@). Thử: tắt/bật Bluetooth iPhone; hoặc vào Cài đặt iPhone → Bluetooth → (i) cạnh TTS Dash → Quên thiết bị này, rồi bấm Kết nối lại.", reason)
            return
        }
        info = why
        central.cancelPeripheralConnection(p)   // didDisconnect -> retryIfWanted -> noi lai
        armWatchdog(4)                          // neu iOS khong bao didDisconnect (ket noi do he thong giu) thi lan sau tinh la loi tiep
    }

    /// Dich loi CoreBluetooth ra tieng Viet de nguoi dung biet phai lam gi.
    private func describe(_ e: Error) -> String {
        let ns = e as NSError
        if ns.domain == CBErrorDomain, let code = CBError.Code(rawValue: ns.code) {
            switch code {
            case .peerRemovedPairingInformation:
                return L("iPhone báo board đã xóa thông tin ghép đôi (vào Cài đặt → Bluetooth → (i) cạnh TTS Dash → Quên thiết bị này, rồi kết nối lại)")
            case .encryptionTimedOut:
                return L("ghép đôi/mã hóa quá thời gian")
            default:
                break
            }
        }
        if ns.domain == CBATTErrorDomain, let code = CBATTError.Code(rawValue: ns.code) {
            switch code {
            case .insufficientEncryption, .insufficientAuthentication:
                return L("board đòi ghép đôi Bluetooth trước")
            default:
                break
            }
        }
        return "\(e.localizedDescription) (\(ns.domain) \(ns.code))"
    }

    // MARK: Kham pha dich vu

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral, link == .discovering else { return }
        if let error = error {
            failHandshake("khám phá dịch vụ lỗi: \(describe(error))")
            return
        }
        guard let svc = peripheral.services?.first(where: { $0.uuid == BLEID.service }) else {
            AppLog.shared.add("BLE", "không thấy dịch vụ TTS Dash (iPhone báo \(peripheral.services?.count ?? 0) dịch vụ khác)")
            failHandshake("thiết bị không có dịch vụ TTS Dash")
            return
        }
        step = L("Khám phá đặc tính (2/3)")
        armWatchdog(12)
        peripheral.discoverCharacteristics([BLEID.nav, BLEID.config, BLEID.event, BLEID.action, BLEID.art], for: svc)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral, link == .discovering else { return }
        if let error = error {
            failHandshake("khám phá đặc tính lỗi: \(describe(error))")
            return
        }
        for c in service.characteristics ?? [] {
            if c.uuid == BLEID.nav { navChar = c }
            if c.uuid == BLEID.config { cfgChar = c }
            if c.uuid == BLEID.event { evtChar = c }
            if c.uuid == BLEID.action { actChar = c }
            if c.uuid == BLEID.art { artChar = c }
        }
        AppLog.shared.add("BLE", "đặc tính: chỉ đường \(navChar != nil ? "có" : "THIẾU"), cấu hình \(cfgChar != nil ? "có" : "THIẾU"), sự kiện \(evtChar != nil ? "có" : "không"), báo bài \(actChar != nil ? "có" : "không"), ảnh bìa \(artChar != nil ? "có" : "không")")
        if navChar != nil && cfgChar != nil {
            authenticate()
        } else {
            info = L("Thiếu characteristic trên board (firmware cũ?).")
            failHandshake("thiếu đặc tính trên board (iPhone giữ bản cũ của danh sách dịch vụ?)")
        }
    }

    // MARK: Xac thuc / cau hinh

    func authenticate() {
        guard let p = peripheral, let c = cfgChar else { return }
        link = .authenticating
        step = L("Xác thực (3/3)")
        pendingCmd = 0x10
        armWatchdog(20)
        AppLog.shared.add("BLE", "gửi mật khẩu xác thực")
        p.writeValue(Data([0x10]) + Data(password.utf8), for: c, type: .withResponse)
    }

    func retryAuth(with newPassword: String) {
        UserDefaults.standard.set(newPassword, forKey: "boardPassword")
        authenticate()
    }

    func sendConfig(_ cmd: UInt8, _ payload: [UInt8]) {
        guard link == .ready, let p = peripheral, let c = cfgChar else { return }
        pendingCmd = cmd
        p.writeValue(Data([cmd]) + Data(payload), for: c, type: .withResponse)
    }

    func setBoardName(_ name: String) {
        let ascii = Array(name.utf8)
        guard (1...20).contains(ascii.count), ascii.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else {
            info = L("Tên phải gồm 1 đến 20 ký tự không dấu.")
            return
        }
        info = L("Đã gửi tên mới. Board sẽ khởi động lại, app tự kết nối lại.")
        sendConfig(0x11, ascii)
    }

    func setBoardPassword(_ pw: String) {
        let ascii = Array(pw.utf8)
        guard (4...16).contains(ascii.count), ascii.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else {
            info = L("Mật khẩu phải gồm 4 đến 16 ký tự không dấu.")
            return
        }
        pendingPassword = pw
        sendConfig(0x12, ascii)
    }

    func setBoardTheme(_ v: Int) {
        boardTheme = v
        info = L("Board sẽ khởi động lại để đổi giao diện.")
        sendConfig(0x13, [UInt8(v == 0 ? 0 : 1)])
    }

    func setBoardNotify(_ on: Bool) {
        boardNotify = on
        notifyWriteAt = Date()
        sendConfig(0x14, [on ? 1 : 0])
    }

    /// Loai thong bao hien tren board: bit0 tin nhan, bit1 cuoc goi den, bit2 cuoc goi nho (firmware v0.21+).
    func setBoardNotifyMask(_ m: Int) {
        let v = m & 7
        boardNotifyMask = v
        notifyWriteAt = Date()
        sendConfig(0x17, [UInt8(v)])
    }

    /// So giay the tin nhan hien tren board, 3...20 (firmware v0.21+).
    func setBoardNotifySecs(_ s: Int) {
        let v = min(20, max(3, s))
        boardNotifySecs = v
        notifyWriteAt = Date()
        sendConfig(0x18, [UInt8(v)])
    }

    /// An noi dung tin nhan tren board, chi hien ten nguoi gui (firmware v0.21+).
    func setBoardHideBody(_ on: Bool) {
        boardHideBody = on
        notifyWriteAt = Date()
        sendConfig(0x19, [on ? 1 : 0])
    }

    /// Bao board hien thu mot thong bao (di qua dung bo loc nhu thong bao that). missed = true: thu the "cuoc goi nho". Firmware v0.21+.
    func sendTestNotification(missed: Bool = false) {
        sendConfig(0x1A, [missed ? 2 : 0])
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == BLEID.config else { return }
        if let error = error {
            info = Lf("Ghi cấu hình lỗi: %@", error.localizedDescription)
            AppLog.shared.add("BLE", "ghi cấu hình lỗi: \(describe(error))")
            if link == .authenticating { failHandshake("gửi mật khẩu lỗi: \(describe(error))") }
            return
        }
        if pendingCmd == 0x12, let pw = pendingPassword {
            UserDefaults.standard.set(pw, forKey: "boardPassword")
            pendingPassword = nil
            info = L("Đã đổi mật khẩu kết nối.")
        }
        if link == .authenticating {
            step = L("Đọc trạng thái (3/3)")
            armWatchdog(20)
        }
        peripheral.readValue(for: characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if let error = error {
            if characteristic.uuid == BLEID.config {
                AppLog.shared.add("BLE", "đọc trạng thái cấu hình lỗi: \(describe(error))")
                if link == .authenticating { failHandshake("đọc trạng thái lỗi: \(describe(error))") }
            }
            return
        }
        guard let d = characteristic.value else { return }
        if characteristic.uuid == BLEID.action {
            handleAction(d)
            return
        }
        guard characteristic.uuid == BLEID.config, d.count >= 3 else { return }
        let b = [UInt8](d)
        let recentWrite = Date().timeIntervalSince(notifyWriteAt) < 1.5
        boardTheme = Int(b[1])
        if !recentWrite { boardNotify = b[2] != 0 }
        if b.count >= 4 { applyFlags(b[3]) }   // firmware v0.20+: byte thu 4 = co trang thai nhac / tin nhan
        if b.count >= 7 {                      // firmware v0.21+: loai thong bao, so giay hien the, an noi dung
            if !recentWrite {
                boardNotifyMask = Int(b[4] & 7)
                boardNotifySecs = min(20, max(3, Int(b[5])))
                boardHideBody = b[6] != 0
            }
            notifySettingsKnown = true
        }
        if b[0] == 1 {
            if link != .ready {
                disarmWatchdog()
                handshakeTries = 0
                link = .ready
                step = ""
                info = ""
                AppLog.shared.add("BLE", "đã xác thực, sẵn sàng (\(boardName))")
                subscribeAction(peripheral)
                startTimeSync()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self = self, self.link == .ready, self.boardProto == 0 else { return }
                    AppLog.shared.add("BLE", "board không báo giao thức bản đồ (firmware rất cũ): dùng giao thức 1")
                    self.boardProto = 1
                    self.onProto?(1)
                }
            }
        } else if link == .authenticating {
            disarmWatchdog()
            step = ""
            AppLog.shared.add("BLE", "board từ chối mật khẩu")
            link = .wrongPassword
        }
    }

    // MARK: Trang thai nhac / tin nhan (firmware v0.20+)

    private func applyFlags(_ raw: UInt8) {
        let f = BoardFlags(raw: raw)
        if !flagsKnown || f != boardFlags {
            AppLog.shared.add("BLE", "trạng thái nhạc/tin nhắn của board: mã hóa \(f.encrypted ? "có" : "chưa"), nhạc \(f.amsReady ? "sẵn sàng" : "chưa"), tin nhắn \(f.ancsReady ? "sẵn sàng" : "chưa")" + (f.encFailed ? ", ghép đôi LỖI" : ""))
        }
        boardFlags = f
        flagsKnown = true
        if let p = peripheral { ancsAuthorized = p.ancsAuthorized }
    }

    private func resetFlags() {
        boardFlags = BoardFlags()
        flagsKnown = false
        ancsAuthorized = false
        notifySettingsKnown = false
        nowPlaying = nil
        wall = WallState()
    }

    /// Doc lai trang thai tu board (man hinh "Tin nhan & nhac" goi vai giay mot lan, phong khi thong bao 0x06 bi lo).
    func refreshStatus() {
        guard link == .ready, let p = peripheral, let c = cfgChar else { return }
        ancsAuthorized = p.ancsAuthorized
        p.readValue(for: c)
    }

    /// Nut "Ghep doi lai / thu noi nhac lai": board yeu cau ma hoa lai (iPhone hoi ghep doi neu da "Quen thiet bi") hoac noi lai dich vu nhac.
    /// Chi gui khi board bao duoc co trang thai (firmware v0.20+); firmware cu khong hieu lenh nay.
    func requestRepair() {
        guard link == .ready, flagsKnown else { return }
        AppLog.shared.add("BLE", "người dùng bấm ghép đôi lại / thử nối nhạc lại")
        sendConfig(0x16, [])
        for delay in [1.5, 4.0, 9.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refreshStatus() }
        }
    }

    // MARK: Gio (app gui gio dia phuong xuong board)

    /// iPhone chi cho board doc gio (CTS) sau khi da ghep doi Bluetooth; app co gio ngay nen gui xuong luon de dong ho tren board hien
    /// du chua ghep doi / chua bat chia se. Dung lenh 0x20 tren kenh su kien (giong app Android). Gui lai moi 2 phut cho chinh xac.
    private func startTimeSync() {
        timeTimer?.invalidate()
        sendTime()
        timeTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.sendTime() }
    }

    private func stopTimeSync() {
        timeTimer?.invalidate()
        timeTimer = nil
    }

    private func sendTime() {
        guard link == .ready, let p = peripheral, let c = evtChar else { return }
        let t = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        guard let h = t.hour, let m = t.minute, let s = t.second else { return }
        p.writeValue(Data([0x20, UInt8(h), UInt8(m), UInt8(s)]), for: c, type: .withResponse)
    }

    // MARK: Ten bai dang phat + anh bia (kenh ACTION va ART)

    /// Bat notify tren ACTION: board se bao ten bai (0x03) va ket qua nhan anh (0x04). Chi can sau khi da xac thuc.
    private func subscribeAction(_ p: CBPeripheral) {
        guard let a = actChar else {
            AppLog.shared.add("ANH", "Board không có kênh báo tên bài (firmware cũ?), không tìm được ảnh bìa")
            return
        }
        p.setNotifyValue(true, for: a)
        if artChar == nil {
            info = L("Board chưa có kênh ảnh bìa: cần nạp firmware mới, hoặc tắt/bật Bluetooth điện thoại rồi kết nối lại.")
        }
    }

    /// Xin board bao lai bai dang phat (tat roi bat lai notify). Dung khi vua bat tinh nang tim anh bia.
    func refreshNowPlaying() {
        guard link == .ready, let p = peripheral, let a = actChar else { return }
        p.setNotifyValue(false, for: a)
        p.setNotifyValue(true, for: a)
    }

    private func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        var v: UInt32 = UInt32(b[o])
        v |= UInt32(b[o + 1]) << 8
        v |= UInt32(b[o + 2]) << 16
        v |= UInt32(b[o + 3]) << 24
        return v
    }

    private func le32(_ v: UInt32) -> [UInt8] {
        return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    /// 0x03 [co][khoa u32][thoi luong u16][do dai ten][do dai nghe si][do dai album][ten][nghe si][album] | 0x04 [khoa u32][ma ket qua]
    /// (0x01 / 0x02 chi dung cho Android: bo qua)
    private func handleAction(_ d: Data) {
        let b = [UInt8](d)
        guard let code = b.first else { return }
        if code == 0x03 && b.count >= 11 {
            let key = u32(b, 2)
            let dur = Int(b[6]) | (Int(b[7]) << 8)
            let lt = Int(b[8])
            let la = Int(b[9])
            let lb = Int(b[10])
            guard b.count >= 11 + lt + la + lb else { return }
            let title = String(decoding: b[11..<(11 + lt)], as: UTF8.self)
            let artist = String(decoding: b[(11 + lt)..<(11 + lt + la)], as: UTF8.self)
            let album = String(decoding: b[(11 + lt + la)..<(11 + lt + la + lb)], as: UTF8.self)
            let np = NowPlaying(key: key, title: title, artist: artist, album: album, durationSec: dur, playing: (b[1] & 1) != 0)
            nowPlaying = np
            onNowPlaying?(np)
        } else if code == 0x04 && b.count >= 6 {
            onArtAck?(u32(b, 1), b[5])
        } else if code == 0x06 && b.count >= 2 {
            applyFlags(b[1])
        } else if code == 0x07 && b.count >= 12 {
            applyWallState(b)
        } else if code == 0x08 && b.count >= 2 {
            applyWallResult(b[1])
        } else if code == 0x05 && b.count >= 2 {
            boardProto = max(1, Int(b[1]))
            AppLog.shared.add("BLE", "board dùng giao thức bản đồ \(boardProto)" + (boardProto >= 3 ? " (board tự giữ tuyến + bản đồ, app chỉ gửi vị trí)" : (boardProto == 2 ? " (gửi đường nhánh thưa, board tự dịch chuyển)" : "")))
            onProto?(boardProto)
        } else if code == 0x09 && b.count >= 5 {
            onNavAck?(b[1], b[2], b[3], b[4])
        }
    }

    // MARK: Gui anh bia
    // Kenh ART: ghi khong phan hoi, moi goi deu phai den du va dung thu tu (khac chi duong: khong duoc bo goi cu).

    private var artQueue: [Data] = []

    /// Gui anh bia (JPEG baseline 196x196, <= 32 KB) cua bai co khoa `key`. Tra ve false neu chua gui duoc (chua ket noi, board khong co kenh ART).
    func sendArt(key: UInt32, jpeg: Data) -> Bool {
        guard link == .ready, let p = peripheral, let c = artChar, jpeg.count > 0, jpeg.count <= 32 * 1024 else { return false }
        let bytes = [UInt8](jpeg)
        artQueue.removeAll()   // anh dang gui do dang bi thay: board se bo anh do khi nhan goi bat dau moi
        var begin: [UInt8] = [0x40]
        begin += le32(key)
        begin += le32(UInt32(bytes.count))
        begin += le32(Crc32.of(jpeg))
        artQueue.append(Data(begin))
        let chunk = max(20, maxWrite) - 5
        var off = 0
        while off < bytes.count {
            let n = min(chunk, bytes.count - off)
            var f: [UInt8] = [0x41]
            f += le32(UInt32(off))
            f += bytes[off..<(off + n)]
            artQueue.append(Data(f))
            off += n
        }
        var end: [UInt8] = [0x42]
        end += le32(key)
        artQueue.append(Data(end))
        flushArt(p, c)
        return true
    }

    /// Day hang doi ghi len kenh ART: anh nen (nguoi dung vua chon, can xong som) di truoc, anh bia nhac doi gui xong anh nen moi di tiep.
    private func flushArt(_ p: CBPeripheral, _ c: CBCharacteristic) {
        while p.canSendWriteWithoutResponse {
            if let d = wallQueue.first {
                p.writeValue(d, for: c, type: .withoutResponse)
                wallQueue.removeFirst()
                wallWritten(d)
            } else if let d = artQueue.first {
                p.writeValue(d, for: c, type: .withoutResponse)
                artQueue.removeFirst()
            } else {
                break
            }
        }
    }

    /// So byte toi da mot lan ghi khong phan hoi.
    var maxWrite: Int { peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 20 }

    // MARK: Anh nen man hinh board (firmware v0.26+)
    // Dung chung kenh ART voi anh bia nhac, ma lenh 0x50...0x54 (xem docs/ANH_NEN.md trong repo firmware):
    // 0x50 [kich thuoc u32][crc32 u32][rong u16][cao u16] bat dau | 0x51 [vi tri u32][du lieu] | 0x52 [kich thuoc u32] ket thuc | 0x53 xoa | 0x54 [do toi 0..90]
    // Board bao lai qua ACTION: 0x07 trang thai (12 byte) va 0x08 [ma ket qua].

    private var wallQueue: [Data] = []
    private var wallUploadTotal = 0       // so goi cua lan gui anh dang chay
    private var wallUploadLeft = 0        // so goi cua lan gui do chua ghi di
    private var wallSentData: Data?
    private var wallWatch: DispatchWorkItem?
    private var wallDimTimer: DispatchWorkItem?
    private var wallDimLastSend = Date.distantPast
    private var wallDimWriteAt = Date.distantPast

    /// Gui anh nen (JPEG baseline 480x272, <= wall.maxJpeg byte). Tra ve false neu chua gui duoc (chua ket noi, board chua bao ho tro, anh qua lon, dang gui anh khac).
    @discardableResult
    func sendWall(jpeg: Data) -> Bool {
        guard link == .ready, let p = peripheral, let c = artChar, wall.known, wall.supported,
              jpeg.count > 0, jpeg.count <= wall.maxJpeg else { return false }
        switch wallUpload {
        case .sending, .saving: return false
        default: break
        }
        let bytes = [UInt8](jpeg)
        var begin: [UInt8] = [0x50]
        begin += le32(UInt32(bytes.count))
        begin += le32(Crc32.of(jpeg))
        begin += [0xE0, 0x01, 0x10, 0x01]   // rong 480 = 0x01E0, cao 272 = 0x0110 (little-endian)
        var q: [Data] = [Data(begin)]
        let chunk = max(20, maxWrite) - 5
        var off = 0
        while off < bytes.count {
            let n = min(chunk, bytes.count - off)
            var f: [UInt8] = [0x51]
            f += le32(UInt32(off))
            f += bytes[off..<(off + n)]
            q.append(Data(f))
            off += n
        }
        var end: [UInt8] = [0x52]
        end += le32(UInt32(bytes.count))
        q.append(Data(end))
        wallQueue.append(contentsOf: q)
        wallUploadTotal = q.count
        wallUploadLeft = q.count
        wallSentData = jpeg
        wallUpload = .sending(0)
        armWallWatch(30, "gửi ảnh")
        AppLog.shared.add("WALL", "gửi ảnh nền \(jpeg.count) byte, \(q.count) gói, mỗi gói tối đa \(chunk + 5) byte")
        flushArt(p, c)
        return true
    }

    /// Xoa anh nen tren board (tro ve giao dien binh thuong).
    func removeWall() {
        guard link == .ready, wall.known, wall.supported else { return }
        switch wallUpload {
        case .sending, .saving: return
        default: break
        }
        wallUpload = .idle
        AppLog.shared.add("WALL", "xóa ảnh nền")
        queueWallCommand([0x53])
    }

    /// Dat do toi anh nen (0...90 %). Goi lien tuc khi keo thanh truot: gioi han toi da ~4 goi / giay, luon gui gia tri cuoi.
    func setWallDim(_ pct: Int) {
        let v = min(90, max(0, pct))
        if wall.dim != v { wall.dim = v }
        wallDimWriteAt = Date()
        wallDimTimer?.cancel()
        let wait = max(0, 0.25 - Date().timeIntervalSince(wallDimLastSend))
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.wallDimTimer = nil
            self.wallDimLastSend = Date()
            self.queueWallCommand([0x54, UInt8(v)])
        }
        wallDimTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)
    }

    /// Xoa thong bao ket qua cu (khi nguoi dung chon anh khac).
    func wallClearStatus() {
        switch wallUpload {
        case .sending, .saving: break
        default: wallUpload = .idle
        }
    }

    private func queueWallCommand(_ bytes: [UInt8]) {
        guard link == .ready, let p = peripheral, let c = artChar else { return }
        wallQueue.append(Data(bytes))
        flushArt(p, c)
    }

    /// Duoc goi moi khi 1 goi trong wallQueue vua duoc ghi di (chi dem cac goi cua lan gui anh: ma 0x50...0x52).
    private func wallWritten(_ d: Data) {
        guard wallUploadLeft > 0, let op = d.first, op >= 0x50, op <= 0x52 else { return }
        wallUploadLeft -= 1
        if wallUploadLeft == 0 {
            wallUpload = .saving
            armWallWatch(25, "board lưu ảnh")
            AppLog.shared.add("WALL", "đã gửi hết dữ liệu, chờ board lưu")
        } else if wallUploadTotal > 0 {
            let frac = Double(wallUploadTotal - wallUploadLeft) / Double(wallUploadTotal)
            if case .sending(let old) = wallUpload, frac - old >= 0.01 {
                wallUpload = .sending(frac)
                armWallWatch(30, "gửi ảnh")
            }
        }
    }

    private func armWallWatch(_ secs: Double, _ what: String) {
        wallWatch?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.wallWatch = nil
            switch self.wallUpload {
            case .sending, .saving:
                self.wallQueue.removeAll()
                self.wallUploadLeft = 0
                AppLog.shared.add("WALL", "quá thời gian chờ (\(what))")
                self.wallUpload = .failed(L("Quá thời gian chờ, board không phản hồi. Hãy đưa điện thoại lại gần board rồi gửi lại."))
            default: break
            }
        }
        wallWatch = item
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: item)
    }

    /// Mat ket noi / huy: bo het hang doi anh nen. Neu dang gui thi bao loi.
    private func wallAbort(_ why: String) {
        wallQueue.removeAll()
        wallUploadLeft = 0
        wallWatch?.cancel()
        wallWatch = nil
        wallDimTimer?.cancel()
        wallDimTimer = nil
        switch wallUpload {
        case .sending, .saving: wallUpload = .failed(why)
        default: break
        }
    }

    /// ACTION 0x07 [giao thuc][co: bit0 co anh, bit1 ho tro, bit2 ban][do toi][JPEG toi da u32][dung luong anh u32]
    private func applyWallState(_ b: [UInt8]) {
        var s = WallState()
        s.known = true
        s.hasImage = (b[2] & 0x01) != 0
        s.supported = (b[2] & 0x02) != 0
        s.busy = (b[2] & 0x04) != 0
        s.dim = min(90, Int(b[3]))
        s.maxJpeg = max(20_000, Int(u32(b, 4)))
        s.bytes = Int(u32(b, 8))
        // vua keo thanh truot: gia tri board bao co the la ban cu dang bay tren duong -> giu gia tri vua dat
        if Date().timeIntervalSince(wallDimWriteAt) < 1.2 { s.dim = wall.dim }
        if s != wall {
            if !wall.known || s.hasImage != wall.hasImage || s.supported != wall.supported {
                AppLog.shared.add("WALL", "board báo ảnh nền: \(s.supported ? "hỗ trợ" : "KHÔNG có vùng nhớ"), \(s.hasImage ? "đang có ảnh \(s.bytes) byte" : "chưa có ảnh"), độ tối \(s.dim)%")
            }
            wall = s
        }
    }

    /// ACTION 0x08 [ma]: 0 da luu va dang hien, 8 da nhan dung dang luu, 9 da xoa, con lai la loi.
    private func applyWallResult(_ code: UInt8) {
        switch code {
        case 8:
            if case .sending = wallUpload { return }   // goi nay khong the den truoc khi gui xong; bo qua neu board bao som
            if wallUpload != .saving {
                wallUpload = .saving
                armWallWatch(25, "board lưu ảnh")
            }
        case 0:
            guard case .saving = wallUpload else { return }   // ket qua khong ai hoi: bo qua
            wallWatch?.cancel()
            wallWatch = nil
            if let d = wallSentData { WallStore.save(d) }
            wallSentData = nil
            wallUpload = .done
            AppLog.shared.add("WALL", "board đã lưu ảnh nền")
        case 9:
            wallWatch?.cancel()
            wallWatch = nil
            WallStore.clear()
            wallUpload = .removed
            AppLog.shared.add("WALL", "board đã xóa ảnh nền")
        default:
            wallWatch?.cancel()
            wallWatch = nil
            wallQueue.removeAll()
            wallUploadLeft = 0
            switch wallUpload {
            case .sending, .saving:
                wallUpload = .failed(BLEManager.wallErrorText(code))
            default: break
            }
            AppLog.shared.add("WALL", "board báo lỗi \(code)")
        }
    }

    static func wallErrorText(_ code: UInt8) -> String {
        switch code {
        case 1: return L("Dữ liệu bị lỗi trên đường truyền. Hãy gửi lại.")
        case 2: return L("Board không đọc được ảnh (cần JPEG 480×272).")
        case 4: return L("Ảnh quá lớn hoặc board hết bộ nhớ.")
        case 5: return L("Board đang bận xử lý ảnh trước. Thử lại sau vài giây.")
        case 6: return L("Board chưa có vùng nhớ ảnh nền: cần nạp đầy đủ firmware bằng USB.")
        case 7: return L("Board ghi bộ nhớ flash bị lỗi.")
        default: return Lf("Board báo lỗi %lld.", Int(code))
        }
    }

    // MARK: Gui chi duong

    /// Hang doi goi cho ghi khong phan hoi. Goi ban do/duong nhanh/ho den lien tuc nen neu hang doi dong qua nhieu thi bo goi cu.
    private var pending: [Data] = []

    /// Hang doi con goi chua gui di (Bluetooth dang nghen).
    var hasBacklog: Bool { !pending.isEmpty }

    func sendNav(_ data: Data) {
        guard link == .ready, let p = peripheral, let c = navChar else {
            if !pending.isEmpty { dropEpoch += 1 }
            pending.removeAll()
            return
        }
        if data.first == 0x00 { pending.removeAll() }          // ket thuc chi dan: bo moi goi cu
        else if pending.count > 30 {
            // nghen: bo hang doi cu (ban do / duong nhanh se co khung moi ngay sau) nhung GIU goi chi dan 0x01 moi nhat vi no quan trong nhat
            let keep = pending.last(where: { $0.first == 0x01 })
            pending.removeAll()
            if let k = keep { pending.append(k) }
            statOverflow += 1
            dropEpoch += 1
        }
        if data.first == 0x01 { pending.removeAll { $0.first == 0x01 } }   // chi can goi chi dan moi nhat dang cho
        pending.append(data)
        if pending.count > statMaxPending { statMaxPending = pending.count }
        flushPending(p, c)
    }

    private func flushPending(_ p: CBPeripheral, _ c: CBCharacteristic) {
        while p.canSendWriteWithoutResponse {
            if let d = pending.first {
                p.writeValue(d, for: c, type: .withoutResponse)
                pending.removeFirst()
            } else if boardProto >= 3, link == .ready, let d = navPull?(maxWrite) {
                p.writeValue(d, for: c, type: .withoutResponse)
            } else {
                break
            }
            statWrites += 1
        }
    }

    /// Navigator co goi moi (vi tri vua do, tuyen moi, o ban do vua dung xong): day di ngay neu Bluetooth con cho.
    func pumpNav() {
        guard link == .ready, let p = peripheral, let c = navChar else { return }
        flushPending(p, c)
    }

    // Thong ke cho nhat ky chan doan (Navigator.heartbeat goi moi 30 giay)
    private var statMaxPending = 0
    private var statWrites = 0
    private var statReady = 0
    private var statOverflow = 0

    /// Tra ve thong ke tu lan goi truoc roi dat lai: hang doi toi da, so goi da ghi, so lan Bluetooth bao "san sang ghi tiep",
    /// so lan phai bo hang doi vi nghen.
    func takeStats() -> String {
        let s = "BLE: hàng đợi tối đa \(statMaxPending) gói, đã ghi \(statWrites) gói, \(statReady) lần báo sẵn sàng, bỏ hàng đợi vì nghẽn \(statOverflow) lần, còn chờ \(pending.count), maxWrite \(maxWrite) B, trạng thái \(link)"
        statMaxPending = pending.count
        statWrites = 0
        statReady = 0
        statOverflow = 0
        return s
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        statReady += 1
        if let c = navChar { flushPending(peripheral, c) }   // chi duong truoc (can ngay), anh bia sau
        if let c = artChar { flushArt(peripheral, c) }
    }
}

import CoreBluetooth
import Foundation

enum BLEID {
    static let service = CBUUID(string: "7D5E0001-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let nav = CBUUID(string: "7D5E0002-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let config = CBUUID(string: "7D5E0003-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let action = CBUUID(string: "7D5E0005-6B1C-4C1E-9A52-3F1B2F9C0A10")   // board -> app (notify): ten bai dang phat, ket qua nhan anh bia
    static let art = CBUUID(string: "7D5E0006-6B1C-4C1E-9A52-3F1B2F9C0A10")      // app -> board: anh bia JPEG
}

struct FoundBoard: Identifiable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral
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
    @Published var info = ""

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var navChar: CBCharacteristic?
    private var cfgChar: CBCharacteristic?
    private var actChar: CBCharacteristic?
    private var artChar: CBCharacteristic?
    private var wantConnected = false
    private var pendingCmd: UInt8 = 0
    private var pendingPassword: String?

    private let lastBoardKey = "lastBoardID"

    /// Phien ban giao thuc ban do board bao qua ACTION 0x05: 1 = cu (gui duong nhanh moi khung), 2 = tap duong nhanh thua o he truc neo.
    /// Mac dinh 1 cho toi khi board bao (board cu khong bao). Dat lai 1 moi lan ket noi / mat ket noi.
    private(set) var boardProto = 1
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
            link = .idle
            endSession()
        }
    }

    // MARK: Quet / ket noi

    func autoConnectOrScan() {
        guard let central = central, central.state == .poweredOn else { return }
        if let s = UserDefaults.standard.string(forKey: lastBoardKey), let id = UUID(uuidString: s),
           let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p)
        } else {
            startScan()
        }
    }

    func startScan() {
        guard let central = central, central.state == .poweredOn else { return }
        found = []
        link = .scanning
        info = ""
        central.scanForPeripherals(withServices: [BLEID.service], options: nil)
    }

    func connect(_ p: CBPeripheral) {
        guard let central = central else { return }
        central.stopScan()
        peripheral = p
        p.delegate = self
        wantConnected = true
        link = .connecting
        info = ""
        central.connect(p, options: nil)
    }

    func disconnect(forget: Bool) {
        wantConnected = false
        if forget { UserDefaults.standard.removeObject(forKey: lastBoardKey) }
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        navChar = nil
        cfgChar = nil
        actChar = nil
        artChar = nil
        endSession()
        link = .idle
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
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: lastBoardKey)
        boardName = peripheral.name ?? "TTS Dash"
        boardProto = 1
        AppLog.shared.add("BLE", "đã kết nối \(boardName) (\(RunState.background ? "chạy nền" : "đang mở"))")
        link = .discovering
        peripheral.discoverServices([BLEID.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        AppLog.shared.add("BLE", "kết nối thất bại (\(RunState.background ? "chạy nền" : "đang mở")): \(error?.localizedDescription ?? "không rõ")")
        info = Lf("Không kết nối được: %@", error?.localizedDescription ?? L("lỗi không rõ"))
        retryIfWanted()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        boardProto = 1
        AppLog.shared.add("BLE", "MẤT KẾT NỐI board (\(RunState.background ? "chạy nền" : "đang mở")): \(error?.localizedDescription ?? "không có lỗi")")
        navChar = nil
        cfgChar = nil
        actChar = nil
        artChar = nil
        endSession()
        retryIfWanted()
    }

    /// Bo hang doi anh bia + bao cho bo tim anh de quen phien cu (board moi ket noi lai se bao lai bai dang phat).
    private func endSession() {
        artQueue.removeAll()
        onSessionEnded?()
    }

    private func retryIfWanted() {
        if wantConnected, let p = peripheral, let central = central, central.state == .poweredOn {
            link = .connecting
            central.connect(p, options: nil)   // iOS giu lenh nay cho den khi board xuat hien lai
        } else if link != .scanning {
            link = .idle
        }
    }

    // MARK: Kham pha dich vu

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svc = peripheral.services?.first(where: { $0.uuid == BLEID.service }) else {
            info = L("Thiết bị này không phải board TTS Dash.")
            return
        }
        peripheral.discoverCharacteristics([BLEID.nav, BLEID.config, BLEID.action, BLEID.art], for: svc)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == BLEID.nav { navChar = c }
            if c.uuid == BLEID.config { cfgChar = c }
            if c.uuid == BLEID.action { actChar = c }
            if c.uuid == BLEID.art { artChar = c }
        }
        if navChar != nil && cfgChar != nil {
            authenticate()
        } else {
            info = L("Thiếu characteristic trên board (firmware cũ?).")
        }
    }

    // MARK: Xac thuc / cau hinh

    func authenticate() {
        guard let p = peripheral, let c = cfgChar else { return }
        link = .authenticating
        pendingCmd = 0x10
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
        sendConfig(0x14, [on ? 1 : 0])
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == BLEID.config else { return }
        if let error = error {
            info = Lf("Ghi cấu hình lỗi: %@", error.localizedDescription)
            return
        }
        if pendingCmd == 0x12, let pw = pendingPassword {
            UserDefaults.standard.set(pw, forKey: "boardPassword")
            pendingPassword = nil
            info = L("Đã đổi mật khẩu kết nối.")
        }
        peripheral.readValue(for: characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let d = characteristic.value else { return }
        if characteristic.uuid == BLEID.action {
            handleAction(d)
            return
        }
        guard characteristic.uuid == BLEID.config, d.count >= 3 else { return }
        let b = [UInt8](d)
        boardTheme = Int(b[1])
        boardNotify = b[2] != 0
        if b[0] == 1 {
            if link != .ready {
                link = .ready
                subscribeAction(peripheral)
            }
        } else if link == .authenticating {
            link = .wrongPassword
        }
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
            onNowPlaying?(np)
        } else if code == 0x04 && b.count >= 6 {
            onArtAck?(u32(b, 1), b[5])
        } else if code == 0x05 && b.count >= 2 {
            boardProto = Int(b[1])
            AppLog.shared.add("BLE", "board dùng giao thức bản đồ \(boardProto)" + (boardProto >= 2 ? " (gửi đường nhánh thưa, board tự dịch chuyển)" : ""))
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

    private func flushArt(_ p: CBPeripheral, _ c: CBCharacteristic) {
        while let d = artQueue.first, p.canSendWriteWithoutResponse {
            p.writeValue(d, for: c, type: .withoutResponse)
            artQueue.removeFirst()
        }
    }

    /// So byte toi da mot lan ghi khong phan hoi.
    var maxWrite: Int { peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 20 }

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
        while let d = pending.first, p.canSendWriteWithoutResponse {
            p.writeValue(d, for: c, type: .withoutResponse)
            pending.removeFirst()
            statWrites += 1
        }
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

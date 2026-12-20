import CoreBluetooth
import Foundation

enum BLEID {
    static let service = CBUUID(string: "7D5E0001-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let nav = CBUUID(string: "7D5E0002-6B1C-4C1E-9A52-3F1B2F9C0A10")
    static let config = CBUUID(string: "7D5E0003-6B1C-4C1E-9A52-3F1B2F9C0A10")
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
    private var wantConnected = false
    private var pendingCmd: UInt8 = 0
    private var pendingPassword: String?

    private let lastBoardKey = "lastBoardID"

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
        link = .discovering
        peripheral.discoverServices([BLEID.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        info = Lf("Không kết nối được: %@", error?.localizedDescription ?? L("lỗi không rõ"))
        retryIfWanted()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        navChar = nil
        cfgChar = nil
        retryIfWanted()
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
        peripheral.discoverCharacteristics([BLEID.nav, BLEID.config], for: svc)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == BLEID.nav { navChar = c }
            if c.uuid == BLEID.config { cfgChar = c }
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
        guard characteristic.uuid == BLEID.config, error == nil, let d = characteristic.value, d.count >= 3 else { return }
        let b = [UInt8](d)
        boardTheme = Int(b[1])
        boardNotify = b[2] != 0
        if b[0] == 1 {
            if link != .ready { link = .ready }
        } else if link == .authenticating {
            link = .wrongPassword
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
        guard link == .ready, let p = peripheral, let c = navChar else { pending.removeAll(); return }
        if data.first == 0x00 { pending.removeAll() }          // ket thuc chi dan: bo moi goi cu
        else if pending.count > 30 { pending.removeAll() }     // nghen: bo goi cu, goi moi se den ngay sau
        pending.append(data)
        flushPending(p, c)
    }

    private func flushPending(_ p: CBPeripheral, _ c: CBCharacteristic) {
        while let d = pending.first, p.canSendWriteWithoutResponse {
            p.writeValue(d, for: c, type: .withoutResponse)
            pending.removeFirst()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if let c = navChar { flushPending(peripheral, c) }
    }
}

import Foundation
import Network

/// Che do thu nghiem: gui cung cac goi du lieu nhu Bluetooth nhung qua Wi-Fi toi ban PC gia lap board
/// (TCP, cong 8765, moi goi co 2 byte do dai little-endian o dau).
final class WifiLink: ObservableObject {
    @Published var isReady = false
    @Published var status = ""
    @Published var host: String = UserDefaults.standard.string(forKey: "wifiHost") ?? ""
    /// IP thu hai (du phong): vd mang Wi-Fi nha va mang iPhone phat ra deu co IP rieng cua may tinh.
    @Published var host2: String = UserDefaults.standard.string(forKey: "wifiHost2") ?? ""

    static let port: UInt16 = 8765
    private var conn: NWConnection?          // ket noi dang dung (IP nao thong truoc)
    private var trying: [String: NWConnection] = [:]
    private var notes: [String: String] = [:]

    /// Thu dong thoi ca hai IP (neu co), IP nao thong truoc thi dung, huy cai con lai.
    func connect() {
        var hosts: [String] = []
        for h in [host, host2] {
            let t = h.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty && !hosts.contains(t) { hosts.append(t) }
        }
        guard !hosts.isEmpty, let port = NWEndpoint.Port(rawValue: WifiLink.port) else { return }
        UserDefaults.standard.set(host.trimmingCharacters(in: .whitespaces), forKey: "wifiHost")
        UserDefaults.standard.set(host2.trimmingCharacters(in: .whitespaces), forKey: "wifiHost2")
        disconnect()
        status = Lf("Đang kết nối tới %@...", hosts.joined(separator: " / "))
        for h in hosts {
            let c = NWConnection(host: NWEndpoint.Host(h), port: port, using: .tcp)
            trying[h] = c
            c.stateUpdateHandler = { [weak self, weak c] st in
                DispatchQueue.main.async {
                    guard let self = self, let c = c else { return }
                    switch st {
                    case .ready:
                        guard self.conn == nil else { c.cancel(); return }
                        self.conn = c
                        for (k, other) in self.trying where k != h { other.cancel() }
                        self.trying = [h: c]
                        self.isReady = true
                        self.status = Lf("Đã kết nối tới PC %@", h)
                    case .waiting(let e):
                        guard self.conn == nil else { return }
                        self.notes[h] = e.localizedDescription
                        self.refreshWaiting()
                    case .failed(let e):
                        if self.conn === c {
                            self.conn = nil
                            self.isReady = false
                            self.status = Lf("Mất kết nối tới PC %@: %@", h, e.localizedDescription)
                        } else if self.conn == nil {
                            self.notes[h] = e.localizedDescription
                            self.refreshWaiting()
                        }
                    case .cancelled:
                        if self.conn === c {
                            self.conn = nil
                            self.isReady = false
                        }
                    default:
                        break
                    }
                }
            }
            c.start(queue: .global())
        }
    }

    private func refreshWaiting() {
        let list = trying.keys.sorted().map { "\($0) (\(notes[$0] ?? L("đang thử")))" }.joined(separator: "; ")
        status = Lf("Chưa tới được PC: %@. Kiểm tra: cùng Wi-Fi, đúng IP, đã bấm Cho phép ở tường lửa Windows.", list)
    }

    func disconnect() {
        for (_, c) in trying { c.cancel() }
        trying = [:]
        notes = [:]
        conn?.cancel()
        conn = nil
        isReady = false
    }

    func send(_ d: Data) {
        guard let c = conn, isReady else { return }
        var f = Data()
        let n = UInt16(clamping: d.count)
        f.append(UInt8(n & 0xFF))
        f.append(UInt8(n >> 8))
        f.append(d)
        c.send(content: f, completion: .contentProcessed { _ in })
    }
}

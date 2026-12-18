import Foundation
import Network

/// Che do thu nghiem: gui cung cac goi du lieu nhu Bluetooth nhung qua Wi-Fi toi ban PC gia lap board
/// (TCP, cong 8765, moi goi co 2 byte do dai little-endian o dau).
final class WifiLink: ObservableObject {
    @Published var isReady = false
    @Published var status = ""
    @Published var host: String = UserDefaults.standard.string(forKey: "wifiHost") ?? ""

    static let port: UInt16 = 8765
    private var conn: NWConnection?

    func connect(to h: String) {
        let hostText = h.trimmingCharacters(in: .whitespaces)
        guard !hostText.isEmpty, let port = NWEndpoint.Port(rawValue: WifiLink.port) else { return }
        UserDefaults.standard.set(hostText, forKey: "wifiHost")
        disconnect()
        status = "Đang kết nối tới \(hostText)..."
        let c = NWConnection(host: NWEndpoint.Host(hostText), port: port, using: .tcp)
        c.stateUpdateHandler = { [weak self] st in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch st {
                case .ready:
                    self.isReady = true
                    self.status = "Đã kết nối tới PC \(hostText)"
                case .waiting(let e):
                    self.isReady = false
                    self.status = "Chưa tới được PC (\(e.localizedDescription)). Kiểm tra: cùng Wi-Fi, đúng IP, đã bấm Cho phép ở tường lửa Windows."
                case .failed(let e):
                    self.isReady = false
                    self.status = "Lỗi kết nối: \(e.localizedDescription)"
                case .cancelled:
                    self.isReady = false
                default:
                    break
                }
            }
        }
        c.start(queue: .global())
        conn = c
    }

    func disconnect() {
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

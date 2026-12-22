import Foundation

/// Ma re, trung voi firmware tren board (README cua xe-dash-guition).
enum Turn: UInt8 {
    case none = 0, straight, left, right, slightLeft, slightRight, uTurn, arrive

    var symbol: String {
        switch self {
        case .none: return "minus"
        case .straight: return "arrow.up"
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .slightLeft: return "arrow.up.left"
        case .slightRight: return "arrow.up.right"
        case .uTurn: return "arrow.uturn.down"
        case .arrive: return "flag.checkered"
        }
    }

    var label: String {
        switch self {
        case .none: return "Không có"
        case .straight: return "Đi thẳng"
        case .left: return "Rẽ trái"
        case .right: return "Rẽ phải"
        case .slightLeft: return "Chếch trái"
        case .slightRight: return "Chếch phải"
        case .uTurn: return "Quay đầu"
        case .arrive: return "Đến nơi"
        }
    }
}

/// Goi du lieu phone -> board.
/// byte0 = 0x01 | byte1 = ma re | byte2-3 = khoang cach den cho re (m, u16) |
/// byte4-5 = ETA (phut, u16) | byte6-9 = quang duong con lai (m, u32) | byte10.. = ten duong ASCII (toi da 39)
struct NavPacket: Equatable {
    var turn: Turn
    var distanceToTurn: Int
    var etaMinutes: Int
    var remainingMeters: Int
    var street: String

    func encode() -> Data {
        var d = Data()
        d.append(0x01)
        d.append(turn.rawValue)
        d.append(contentsOf: le16(distanceToTurn))
        d.append(contentsOf: le16(etaMinutes))
        let r = UInt32(clamping: max(0, remainingMeters))
        d.append(contentsOf: [UInt8(r & 0xFF), UInt8((r >> 8) & 0xFF), UInt8((r >> 16) & 0xFF), UInt8((r >> 24) & 0xFF)])
        d.append(contentsOf: Array(NavPacket.ascii(street, maxLength: 39).utf8))
        return d
    }

    static func clearPacket() -> Data { Data([0x00]) }

    private func le16(_ v: Int) -> [UInt8] {
        let x = UInt16(clamping: max(0, v))
        return [UInt8(x & 0xFF), UInt8(x >> 8)]
    }

    /// Bo dau tieng Viet, ky tu la thanh '?', cat toi da maxLength.
    static func ascii(_ s: String, maxLength: Int) -> String {
        let replaced = s.replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "Đ", with: "D")
        let folded = replaced.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
        var out = ""
        for u in folded.unicodeScalars {
            if u.value >= 0x20 && u.value < 0x7F {
                out.unicodeScalars.append(u)
            } else {
                out.append("?")
            }
            if out.count >= maxLength { break }
        }
        return out
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

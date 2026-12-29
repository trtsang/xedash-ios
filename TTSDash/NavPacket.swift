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

extension Turn {
    /// Ma cu gan nhat cho board firmware < 0.31 (chi biet 0...7).
    init(_ k: NavTurn, angle: Double) {
        switch k {
        case .none, .straight: self = .straight
        case .left, .sharpLeft: self = .left
        case .right, .sharpRight: self = .right
        case .slightLeft, .keepLeft: self = .slightLeft
        case .slightRight, .keepRight: self = .slightRight
        case .uTurn, .uTurnRight: self = .uTurn
        case .roundabout: self = Geo.turn(forDelta: angle)
        case .arrive, .arriveLeft, .arriveRight: self = .arrive
        }
    }
}

extension NavTurn {
    var symbol: String {
        switch self {
        case .none, .straight: return "arrow.up"
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .slightLeft, .keepLeft: return "arrow.up.left"
        case .slightRight, .keepRight: return "arrow.up.right"
        case .sharpLeft: return "arrow.turn.down.left"
        case .sharpRight: return "arrow.turn.down.right"
        case .uTurn, .uTurnRight: return "arrow.uturn.down"
        case .roundabout: return "arrow.counterclockwise.circle"
        case .arrive, .arriveLeft, .arriveRight: return "flag.checkered"
        }
    }
    /// Loi de hien tren dien thoai (da dich).
    func label(exitNo: Int) -> String {
        switch self {
        case .none, .straight: return L("Đi thẳng")
        case .left: return L("Rẽ trái")
        case .right: return L("Rẽ phải")
        case .slightLeft: return L("Chếch trái")
        case .slightRight: return L("Chếch phải")
        case .sharpLeft: return L("Ngoặt trái")
        case .sharpRight: return L("Ngoặt phải")
        case .keepLeft: return L("Giữ bên trái")
        case .keepRight: return L("Giữ bên phải")
        case .uTurn, .uTurnRight: return L("Quay đầu")
        case .roundabout: return exitNo > 0 ? Lf("Vòng xuyến, lối ra thứ %lld", exitNo) : L("Vòng xuyến")
        case .arrive: return L("Đến nơi")
        case .arriveLeft: return L("Đến nơi, bên trái")
        case .arriveRight: return L("Đến nơi, bên phải")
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
    // Chi de hien tren dien thoai, khong nam trong goi 0x01
    var kind = NavTurn.straight
    var exitNo = 0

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

import Foundation
import Security
import UIKit

/// Khoa VIETMAP va the kich hoat: giu trong Keychain cua may, khong vao nhat ky, khong vao ma nguon.
enum VietMapKey {
    enum Slot: String { case services, tiles, token, until, server }
    private static var cached: [Slot: String] = [:]
    private static let lock = NSLock()

    private static func query(_ s: Slot) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "vn.ttsdash.vietmap", kSecAttrAccount as String: s.rawValue]
    }
    /// "" = chua co.
    static func get(_ s: Slot) -> String {
        lock.lock(); defer { lock.unlock() }
        if let c = cached[s] { return c }
        var r = query(s)
        r[kSecReturnData as String] = true
        var out: AnyObject?
        let st = SecItemCopyMatching(r as CFDictionary, &out)
        if st != errSecSuccess && st != errSecItemNotFound { return "" }        // may vua khoi dong, chua mo khoa lan nao: lan sau doc lai
        let v = (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        cached[s] = v
        return v
    }
    @discardableResult
    static func save(_ s: Slot, _ raw: String) -> Bool {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock(); defer { lock.unlock() }
        SecItemDelete(query(s) as CFDictionary)
        cached[s] = nil
        if v.isEmpty { return true }
        var a = query(s)
        a[kSecValueData as String] = Data(v.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly   // tinh lai duong luc man hinh khoa van doc duoc
        return SecItemAdd(a as CFDictionary, nil) == errSecSuccess
    }

    /// May chu cua ban ban ra: dien dia chi vao day truoc khi dung ban cho khach. Rong: nguoi thu nghiem tu nhap dia chi trong Cai dat.
    static let builtInServer = ""
    static var server: String { builtInServer.isEmpty ? get(.server) : builtInServer }

    /// Khong doi ngay ca khi xoa thong bao / cap nhat app.
    static var device: String { UIDevice.current.identifierForVendor?.uuidString ?? "khong-ro" }

    /// Cach goi VIETMAP hien tai: da kich hoat thi qua may chu, khong thi khoa rieng; nil = chua co gi.
    static var access: VietMap.Access? {
        let t = get(.token), b = server
        if !t.isEmpty, !b.isEmpty { return .server(base: b, token: t) }
        let k = get(.services)
        return k.isEmpty ? nil : .key(k)
    }

    /// Nguon ban do cho board.
    static var tileSource: MapTileStore.Source {
        let t = get(.token), b = server
        if !t.isEmpty, !b.isEmpty {
            return .init(id: "vms\(t.hashValue)", name: "VIETMAP", folder: "vm15", zoom: 15, schema: .vietmap, index: b + "/v1/tiles.json", header: "Bearer " + t, days: 7, isPrivate: true)
        }
        let k = get(.tiles)
        if !k.isEmpty, let e = k.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            return .init(id: "vmk\(k.hashValue)", name: "VIETMAP", folder: "vm15", zoom: 15, schema: .vietmap, index: "https://maps.vietmap.vn/maps/styles/tm/style.json?apikey=" + e, suffix: "?apikey=" + e, days: 7, isPrivate: true)
        }
        return .openFreeMap
    }
}

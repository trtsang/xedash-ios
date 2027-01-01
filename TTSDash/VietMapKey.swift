import Foundation
import Security

/// Khoa VIETMAP cua nguoi dung: giu trong Keychain cua may, khong vao nhat ky, khong vao ma nguon.
enum VietMapKey {
    private static let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "vn.ttsdash.vietmap", kSecAttrAccount as String: "services"]
    private static var cached: String?

    /// "" = chua co khoa.
    static var value: String {
        if let c = cached { return c }
        var r = q
        r[kSecReturnData as String] = true
        var out: AnyObject?
        let st = SecItemCopyMatching(r as CFDictionary, &out)
        if st != errSecSuccess && st != errSecItemNotFound { return "" }        // may vua khoi dong, chua mo khoa lan nao: lan sau doc lai
        let s = (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        cached = s
        return s
    }

    @discardableResult
    static func save(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(q as CFDictionary)
        cached = nil
        if s.isEmpty { return true }
        var a = q
        a[kSecValueData as String] = Data(s.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly   // tinh lai duong luc man hinh khoa van doc duoc
        return SecItemAdd(a as CFDictionary, nil) == errSecSuccess
    }
}

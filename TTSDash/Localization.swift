import Foundation
import SwiftUI

/// Ngon ngu giao dien app: "vi" (mac dinh) hoac "en". Luu trong UserDefaults key "appLang".
/// - Chuoi literal trong SwiftUI (Text("..."), Button("...")...) duoc dich nho .environment(\.locale) + en.lproj/Localizable.strings.
/// - Chuoi thuong (String tra ve tu ham, thong bao) goi L("...") (khong noi suy) hoac Lf("... %@", args).
enum AppLang {
    static let key = "appLang"
    static var code: String { UserDefaults.standard.string(forKey: key) == "en" ? "en" : "vi" }
    static var locale: Locale { Locale(identifier: code) }

    fileprivate static var enBundle: Bundle? = {
        guard let path = Bundle.main.path(forResource: "en", ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }()
}

/// Dich mot chuoi tieng Viet (khoa = chinh chuoi do) sang ngon ngu dang chon; khong co ban dich thi giu nguyen.
func L(_ vi: String) -> String {
    guard AppLang.code == "en", let b = AppLang.enBundle else { return vi }
    return b.localizedString(forKey: vi, value: vi, table: nil)
}

/// Nhu L nhung co tham so dinh dang (%@, %lld...).
func Lf(_ vi: String, _ args: CVarArg...) -> String {
    String(format: L(vi), arguments: args)
}

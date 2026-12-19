import Foundation

/// Cai dat cho Dev mode (luu ben vung).
final class DevSettings: ObservableObject {
    static let shared = DevSettings()

    /// Da mo khoa Dev mode (bam logo 10 lan).
    @Published var unlocked: Bool { didSet { UserDefaults.standard.set(unlocked, forKey: "devUnlocked") } }
    /// Dung thu khi chua co board (cho vao ban do du khong ket noi).
    @Published var trial: Bool { didSet { UserDefaults.standard.set(trial, forKey: "devTrial") } }
    /// Toc do xe gia lap khi thu chi duong (km/h).
    @Published var simSpeedKmh: Double { didSet { UserDefaults.standard.set(simSpeedKmh, forKey: "devSimSpeed") } }

    private init() {
        let d = UserDefaults.standard
        unlocked = d.bool(forKey: "devUnlocked")
        trial = d.bool(forKey: "devTrial")
        let s = d.double(forKey: "devSimSpeed")
        simSpeedKmh = s > 0 ? s : 30
    }
}

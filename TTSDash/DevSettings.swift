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

    /// Ve du lieu OSM dang gui chong len ban do dien thoai de doi chieu voi thuc te.
    @Published var showOSM: Bool { didSet { UserDefaults.standard.set(showOSM, forKey: "devShowOSM") } }

    /// Tan so gui ban do/duong nhanh/ho ve board (lan/giay). Tu ha xuong khi ket noi Bluetooth bi nghen.
    @Published var mapHz: Double { didSet { UserDefaults.standard.set(mapHz, forKey: "devMapHz") } }
    /// Bu tre GPS (giay): cong them vao tuoi cua vi tri gui cho board (giao thuc 3), vi bo dinh vi cua iPhone loc / lam muot nen luon cham hon thuc te mot chut.
    @Published var gpsLead: Double { didSet { UserDefaults.standard.set(gpsLead, forKey: "devGpsLead") } }
    /// Noi board voi tuy chon RequiresANCS (iOS tu ghep doi + xin chia se thong bao). Mac dinh bat; tat de thu neu gap loi ghep doi.
    @Published var requireANCS: Bool { didSet { UserDefaults.standard.set(requireANCS, forKey: "devRequireANCS") } }
    /// Giu man hinh sang khi dang dan duong (tuy chon trong Cai dat).
    @Published var keepAwake: Bool { didSet { UserDefaults.standard.set(keepAwake, forKey: "keepAwake") } }

    private init() {
        let d = UserDefaults.standard
        unlocked = d.bool(forKey: "devUnlocked")
        trial = d.bool(forKey: "devTrial")
        showOSM = d.bool(forKey: "devShowOSM")
        let s = d.double(forKey: "devSimSpeed")
        simSpeedKmh = s > 0 ? s : 30
        let h = d.double(forKey: "devMapHz")
        mapHz = h >= 4 ? min(h, 20) : 10
        gpsLead = d.object(forKey: "devGpsLead") == nil ? 0.25 : min(1.5, max(0, d.double(forKey: "devGpsLead")))
        keepAwake = d.bool(forKey: "keepAwake")
        requireANCS = d.object(forKey: "devRequireANCS") == nil ? true : d.bool(forKey: "devRequireANCS")
    }
}

import CoreLocation
import Foundation

/// Boc CLLocationManager: cap nhat vi tri GPS cua iPhone.
///
/// CHINH SACH (tu 0.14.1): GPS chi chay khi that su can, de khong lam nong / lag may va khong hien dau dinh vi xanh vo ich:
///  * man hinh ban do dang mo va app dang o phia truoc  -> 10 m, khong chay nen;
///  * dang dan duong (ke ca mo phong)                   -> do chinh xac cao nhat, chay nen, hien dau dinh vi xanh (dung nhu ban chat);
///  * vua duoc iOS mo lai giua chuyen di dang luu        -> bat toi da 2 phut de tinh lai tuyen va dan duong tiep;
///  * con lai (man hinh chinh, app o nen khong dan duong) -> TAT HAN. Khong co chuyen di luu thi cung tat luon su kien "doi vi tri lon"
///    (truoc day su kien do danh thuc app o nen roi bat GPS do chinh xac cao lien tuc ma khong ai tat).
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// Vi tri moi nhat. Co y KHONG de @Published: cap nhat moi giay se bat SwiftUI ve lai ca man hinh ban do ma khong ai can
    /// (cac man hinh chi doc vi tri luc nguoi dung bam tim duong / tim dia diem).
    private(set) var location: CLLocation?
    @Published var status: CLAuthorizationStatus = .notDetermined

    /// Goi moi khi co vi tri that moi.
    var onLocation: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()
    /// Info.plist (do workflow them) co UIBackgroundModes "location" thi moi duoc bat allowsBackgroundLocationUpdates (neu khong iOS bao loi sap app).
    private let canRunInBackground: Bool = {
        guard let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] else { return false }
        return modes.contains("location")
    }()

    private var screenWantsFix = false      // man hinh ban do dang mo
    private var navigating = false          // dang dan duong
    private var foreground = true           // app dang o phia truoc
    private var resumeUntil = Date.distantPast   // cua so "khoi phuc chuyen di" sau khi iOS mo lai app
    private var running = false             // dang gui startUpdatingLocation
    private var resumeTimer: Timer?
    private var askedAlways = false

    override init() {
        super.init()
        manager.delegate = self
        status = manager.authorizationStatus
        applyProfile()
    }

    // MARK: Giao dien dieu khien

    /// Man hinh ban do mo: can vi tri (khi app o phia truoc).
    func start() {
        screenWantsFix = true
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()   // bat GPS sau khi nguoi dung tra loi (locationManagerDidChangeAuthorization)
        }
        evaluate()
    }

    /// Man hinh ban do dong: neu khong dan duong thi tat GPS.
    func stop() {
        screenWantsFix = false
        evaluate()
    }

    /// Navigator bao bat dau / ket thuc dan duong.
    func setNavigating(_ on: Bool) {
        navigating = on
        if on, manager.authorizationStatus == .authorizedWhenInUse, !askedAlways {
            askedAlways = true
            manager.requestAlwaysAuthorization()   // xin "Luon luon" de GPS khong bi cat khi app chay nen (iOS chi hoi toi da 1 lan)
        }
        evaluate()
    }

    /// App len phia truoc / xuong nen.
    func setForeground(_ fg: Bool) {
        foreground = fg
        evaluate()
    }

    /// App vua duoc mo (hoac iOS mo lai o nen) va co chuyen di dang luu: bat GPS toi da `seconds` giay de tinh lai tuyen + dan duong tiep.
    /// Dan duong that su bat dau thi setNavigating(true) giu GPS tiep; khong thi het gio la tat.
    func beginResumeWindow(seconds: TimeInterval = 120) {
        resumeUntil = Date().addingTimeInterval(seconds)
        resumeTimer?.invalidate()
        resumeTimer = Timer.scheduledTimer(withTimeInterval: seconds + 0.5, repeats: false) { [weak self] _ in self?.evaluate() }
        evaluate()
    }

    /// Mo lai o che do nen: chi giu su kien doi vi tri lon neu con chuyen di luu; khong bat GPS lien tuc.
    func startPassive() {
        refreshRelaunchMonitoring()
        if TripStore.load() != nil { beginResumeWindow() }
    }

    /// Xin quyen "Luon luon" de GPS khong bi cat khi app chay nen (iOS hoi them 1 lan sau khi da cap "Khi dung app").
    func requestAlways() {
        if manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
    }

    /// Dang ky / huy su kien doi vi tri lon (~500 m): chi khi quyen "Luon luon" VA con chuyen di dang luu.
    /// iOS giu dang ky nay ca khi app bi tat, nen khong co chuyen di thi PHAI huy, neu khong iOS cu danh thuc app o nen.
    func refreshRelaunchMonitoring() {
        let want = manager.authorizationStatus == .authorizedAlways
            && CLLocationManager.significantLocationChangeMonitoringAvailable()
            && TripStore.load() != nil
        if want {
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.stopMonitoringSignificantLocationChanges()
        }
    }

    // MARK: Quyet dinh

    private var resuming: Bool { Date() < resumeUntil }

    private func evaluate() {
        let s = manager.authorizationStatus
        let authorized = s == .authorizedWhenInUse || s == .authorizedAlways
        let reason: String
        if navigating { reason = "dẫn đường" }
        else if resuming { reason = "khôi phục chuyến đi" }
        else if screenWantsFix && foreground { reason = "bản đồ" }
        else { reason = "" }
        let want = authorized && !reason.isEmpty
        applyProfile()
        if want && !running {
            running = true
            manager.startUpdatingLocation()
            AppLog.shared.add("GPS", "bật định vị (\(reason))")
        } else if !want && running {
            running = false
            manager.stopUpdatingLocation()
            AppLog.shared.add("GPS", "tắt định vị (không cần dùng)")
        }
    }

    /// Do chinh xac cao + chay nen CHI khi dan duong / khoi phuc chuyen di; con lai 10 m, khong chay nen, khong dau dinh vi xanh.
    private func applyProfile() {
        let precise = navigating || resuming
        manager.desiredAccuracy = precise ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = precise ? kCLDistanceFilterNone : 10
        manager.activityType = precise ? .automotiveNavigation : .other
        manager.pausesLocationUpdatesAutomatically = !precise
        if canRunInBackground {
            manager.allowsBackgroundLocationUpdates = precise
            manager.showsBackgroundLocationIndicator = precise
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        // KHONG tu bat GPS o day: iOS goi ham nay ngay khi tao CLLocationManager, ke ca khi app bi danh thuc ngam. Chi danh gia lai theo nhu cau.
        evaluate()
        refreshRelaunchMonitoring()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        location = l
        onLocation?(l)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Bo qua loi tam thoi (vi du khong co GPS trong nha).
    }
}

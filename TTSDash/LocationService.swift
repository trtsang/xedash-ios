import CoreLocation
import Foundation

/// Boc CLLocationManager: cap nhat vi tri GPS cua iPhone.
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// Vi tri moi nhat. Co y KHONG de @Published: cap nhat moi giay se bat SwiftUI ve lai ca man hinh ban do ma khong ai can
    /// (cac man hinh chi doc vi tri luc nguoi dung bam tim duong / tim dia diem).
    private(set) var location: CLLocation?
    @Published var status: CLAuthorizationStatus = .notDetermined

    /// Goi moi khi co vi tri that moi.
    var onLocation: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        // Chay nen: thoat app / khoa man hinh van nhan GPS va gui chi duong ve board (can UIBackgroundModes = location)
        if Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") is [String] {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
        status = manager.authorizationStatus
    }

    func start() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
        startRelaunchMonitoring()
    }

    /// Dung nhan GPS lien tuc (khi xuong nen ma khong dan duong: do ton pin, iOS cung de app ngu yen).
    /// Neu da cap "Luon luon" thi van giu su kien doi vi tri lon de iOS mo lai app khi can.
    func stop() {
        manager.stopUpdatingLocation()
    }

    /// Mo lai o che do nen khi khong co chuyen di nao dang luu: khong bat GPS lien tuc, chi giu su kien doi vi tri lon.
    func startPassive() {
        startRelaunchMonitoring()
    }

    /// Co quyen "Luon luon": dang ky su kien doi vi tri lon (~500 m). Neu iOS da tat app (het RAM) giua chuyen di,
    /// khi xe di chuyen iOS se tu mo lai app o che do nen de dan duong + gui board tiep tuc (khong can mo man hinh).
    private func startRelaunchMonitoring() {
        if manager.authorizationStatus == .authorizedAlways, CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }
    }

    /// Xin quyen "Luon luon" de GPS khong bi cat khi app chay nen (iOS hoi them 1 lan sau khi da cap "Khi dung app").
    func requestAlways() {
        if manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
            startRelaunchMonitoring()
        }
        if status == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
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

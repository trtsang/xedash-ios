import CoreLocation
import Foundation

/// Boc CLLocationManager: cap nhat vi tri GPS cua iPhone.
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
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
    }

    /// Xin quyen "Luon luon" de GPS khong bi cat khi app chay nen (iOS hoi them 1 lan sau khi da cap "Khi dung app").
    func requestAlways() {
        if manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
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

import Foundation
import CoreLocation
import DMeshCore

public final class LocationService: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    public static let shared = LocationService()
    
    private let locationManager = CLLocationManager()
    private let lock = NSLock()
    private var currentLocation: DMeshLocation?
    public var onLocationUpdated: ((DMeshLocation) -> Void)?
    
    public var lastKnownLocation: DMeshLocation? {
        lock.lock()
        defer { lock.unlock() }
        return currentLocation
    }
    
    public var onAuthorizationChanged: ((CLAuthorizationStatus) -> Void)?
    
    public var authorizationStatus: CLAuthorizationStatus {
        locationManager.authorizationStatus
    }
    
    public override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 2.0 // Update on 2 meter change
    }
    
    public func requestPermission() {
        #if os(iOS)
        let status = locationManager.authorizationStatus
        if status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
        #elseif os(macOS)
        // On macOS, startUpdatingLocation prompts if necessary
        #endif
        locationManager.startUpdatingLocation()
    }
    
    public func startUpdating() {
        locationManager.startUpdatingLocation()
    }
    
    public func stopUpdating() {
        locationManager.stopUpdatingLocation()
    }
    
    // MARK: - CLLocationManagerDelegate
    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        onAuthorizationChanged?(status)
        #if os(iOS)
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
        }
        #elseif os(macOS)
        if status == .authorizedAlways {
            manager.startUpdatingLocation()
        }
        #endif
    }
    
    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        
        let dmeshLoc = DMeshLocation(
            latitude: latest.coordinate.latitude,
            longitude: latest.coordinate.longitude,
            altitude: latest.altitude,
            accuracy: latest.horizontalAccuracy,
            timestamp: latest.timestamp
        )
        
        lock.lock()
        currentLocation = dmeshLoc
        lock.unlock()
        
        onLocationUpdated?(dmeshLoc)
    }
    
    public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DMeshLogger.shared.error("LocationManager error: \(error.localizedDescription)")
    }
}

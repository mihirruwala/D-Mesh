import Foundation
import CoreLocation
import DMeshCore

/// Human-readable resolved location representation
public struct ResolvedLocationInfo: Codable, Equatable, Hashable, Sendable {
    public let primaryName: String          // e.g. "VIT Technology Tower", "Anna Salai Road"
    public let secondaryDetails: String     // e.g. "Vellore, Tamil Nadu, India"
    public let latitude: Double
    public let longitude: Double
    public let altitude: Double?
    public let accuracy: Double
    public let isCached: Bool
    public let resolvedAt: Date
    
    public var formattedCoordinates: String {
        let latDir = latitude >= 0 ? "N" : "S"
        let lonDir = longitude >= 0 ? "E" : "W"
        return String(format: "%.6f° %@, %.6f° %@", abs(latitude), latDir, abs(longitude), lonDir)
    }
    
    public var formattedAccuracy: String {
        return String(format: "±%.1fm GPS Accuracy", accuracy)
    }
}

/// Offline-first location intelligence engine.
/// Reverse-geocodes WGS84 coordinates into human-readable landmarks/localities without paid APIs,
/// caches results locally on disk, and never fabricates building names.
public final class LocationIntelligenceService: @unchecked Sendable {
    public static let shared = LocationIntelligenceService()
    
    private let geocoder = CLGeocoder()
    private let cacheFile: URL
    private let lock = NSLock()
    private var cache: [String: ResolvedLocationInfo] = [:]
    
    public init() {
        let fileManager = FileManager.default
        let baseDir = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.cacheFile = baseDir.appendingPathComponent("dmesh_location_cache.json")
        loadCache()
    }
    
    // MARK: - Cache Persistence
    
    private func loadCache() {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: cacheFile),
              let loaded = try? JSONDecoder().decode([String: ResolvedLocationInfo].self, from: data) else {
            return
        }
        self.cache = loaded
    }
    
    private func saveCache() {
        lock.lock()
        let data = try? JSONEncoder().encode(cache)
        lock.unlock()
        if let data = data {
            try? data.write(to: cacheFile)
        }
    }
    
    private func cacheKey(latitude: Double, longitude: Double) -> String {
        // Round to ~11 meters precision (4 decimal places)
        return String(format: "%.4f,%.4f", latitude, longitude)
    }
    
    // MARK: - Reverse Geocoding
    
    /// Resolves real GPS coordinates into verified landmarks/localities
    public func resolve(location: DMeshLocation, completion: @escaping (ResolvedLocationInfo) -> Void) {
        let key = cacheKey(latitude: location.latitude, longitude: location.longitude)
        
        // 1. Check local offline cache
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            completion(cached)
            return
        }
        
        // Check for nearby cached location within 50 meters
        for (_, entry) in cache {
            let dist = distanceBetween(
                lat1: location.latitude, lon1: location.longitude,
                lat2: entry.latitude, lon2: entry.longitude
            )
            if dist < 50.0 {
                lock.unlock()
                completion(entry)
                return
            }
        }
        lock.unlock()
        
        // 2. Perform free Apple CoreLocation reverse geocode
        let clLoc = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
            altitude: location.altitude ?? 0.0,
            horizontalAccuracy: location.accuracy,
            verticalAccuracy: -1,
            timestamp: location.timestamp
        )
        
        geocoder.reverseGeocodeLocation(clLoc) { [weak self] placemarks, error in
            guard let self = self else { return }
            
            if let pm = placemarks?.first {
                // Extract best available verified names without fabrication
                let primary: String
                if let name = pm.name, !name.isEmpty, name != pm.thoroughfare {
                    primary = name
                } else if let areas = pm.areasOfInterest?.first, !areas.isEmpty {
                    primary = areas
                } else if let thoroughfare = pm.thoroughfare, !thoroughfare.isEmpty {
                    primary = thoroughfare
                } else if let subLocality = pm.subLocality, !subLocality.isEmpty {
                    primary = subLocality
                } else if let locality = pm.locality, !locality.isEmpty {
                    primary = locality
                } else {
                    primary = "Sector Coordinate Fix"
                }
                
                var detailsParts: [String] = []
                if let subLocality = pm.subLocality, subLocality != primary { detailsParts.append(subLocality) }
                if let locality = pm.locality, locality != primary { detailsParts.append(locality) }
                if let adminArea = pm.administrativeArea { detailsParts.append(adminArea) }
                if let country = pm.country { detailsParts.append(country) }
                
                let details = detailsParts.isEmpty ? "Verified Geographic Position" : detailsParts.joined(separator: ", ")
                
                let info = ResolvedLocationInfo(
                    primaryName: primary,
                    secondaryDetails: details,
                    latitude: location.latitude,
                    longitude: location.longitude,
                    altitude: location.altitude,
                    accuracy: location.accuracy,
                    isCached: false,
                    resolvedAt: Date()
                )
                
                self.lock.lock()
                self.cache[key] = info
                self.lock.unlock()
                self.saveCache()
                
                DispatchQueue.main.async {
                    completion(info)
                }
            } else {
                // Completely offline or resolution failed: provide verified coordinate fallback
                let fallback = ResolvedLocationInfo(
                    primaryName: "Disaster Sector Coordinates",
                    secondaryDetails: "Offline Satellite / Mesh Fix",
                    latitude: location.latitude,
                    longitude: location.longitude,
                    altitude: location.altitude,
                    accuracy: location.accuracy,
                    isCached: true,
                    resolvedAt: Date()
                )
                DispatchQueue.main.async {
                    completion(fallback)
                }
            }
        }
    }
    
    private func distanceBetween(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6378137.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) +
                cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) *
                sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(1 - a))
        return r * c
    }
}

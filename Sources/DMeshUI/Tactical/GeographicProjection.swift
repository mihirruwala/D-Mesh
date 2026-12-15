import Foundation
import simd
import DMeshCore

/// Converts between real-world Geographic Coordinates (WGS84 Lat/Lon/Alt) and
/// Local 3D Cartesian coordinates (X: East, Y: Up, Z: South/Negative North)
/// centered around a dynamic reference origin.
public struct GeographicProjection: Sendable {
    /// WGS84 equatorial radius in meters
    public static let earthRadiusMeters: Double = 6378137.0
    
    /// Reference origin for local tangent plane
    public let origin: DMeshLocation
    
    /// Scale factor: real-world meters to 3D scene units (default: 1.0 unit = 1.0 meter)
    public let metersPerUnit: Double
    
    public init(origin: DMeshLocation, metersPerUnit: Double = 1.0) {
        self.origin = origin
        self.metersPerUnit = max(0.0001, metersPerUnit)
    }
    
    // MARK: - Forward Projection (GPS -> 3D Scene)
    
    /// Projects a geographic GPS coordinate to local 3D Cartesian coordinates (SIMD3<Float>).
    /// - Parameter location: Target location
    /// - Returns: SIMD3<Float> where X = East (+), Y = Up (+), Z = North (-)
    public func project(_ location: DMeshLocation) -> SIMD3<Float> {
        let latRad = location.latitude * .pi / 180.0
        let lonRad = location.longitude * .pi / 180.0
        let originLatRad = origin.latitude * .pi / 180.0
        let originLonRad = origin.longitude * .pi / 180.0
        
        let dLat = latRad - originLatRad
        let dLon = lonRad - originLonRad
        let midLat = (latRad + originLatRad) / 2.0
        
        // Equirectangular local tangent approximation
        let eastMeters = Self.earthRadiusMeters * dLon * cos(midLat)
        let northMeters = Self.earthRadiusMeters * dLat
        let upMeters = (location.altitude ?? 0.0) - (origin.altitude ?? 0.0)
        
        let x = Float(eastMeters / metersPerUnit)
        let y = Float(upMeters / metersPerUnit)
        let z = Float(-northMeters / metersPerUnit) // Negative Z is North in standard 3D camera coords
        
        return SIMD3<Float>(x, y, z)
    }
    
    // MARK: - Inverse Projection (3D Scene -> GPS)
    
    /// Converts a local 3D coordinate back to approximate WGS84 GPS coordinates.
    public func unproject(_ scenePosition: SIMD3<Float>) -> DMeshLocation {
        let eastMeters = Double(scenePosition.x) * metersPerUnit
        let northMeters = Double(-scenePosition.z) * metersPerUnit
        let upMeters = Double(scenePosition.y) * metersPerUnit + (origin.altitude ?? 0.0)
        
        let originLatRad = origin.latitude * .pi / 180.0
        let originLonRad = origin.longitude * .pi / 180.0
        
        let dLat = northMeters / Self.earthRadiusMeters
        let latRad = originLatRad + dLat
        let midLat = (latRad + originLatRad) / 2.0
        let dLon = eastMeters / (Self.earthRadiusMeters * cos(midLat))
        let lonRad = originLonRad + dLon
        
        let lat = latRad * 180.0 / .pi
        let lon = lonRad * 180.0 / .pi
        
        return DMeshLocation(
            latitude: lat,
            longitude: lon,
            altitude: upMeters,
            accuracy: origin.accuracy,
            timestamp: Date()
        )
    }
    
    // MARK: - Scale & Metric Helpers
    
    /// Converts GPS horizontal accuracy in meters to 3D scene radius
    public func accuracyRadiusInScene(accuracyMeters: Double) -> Float {
        return Float(max(1.0, accuracyMeters) / metersPerUnit)
    }
    
    /// Computes great-circle (Haversine) distance between two locations in meters
    public static func distanceBetween(from: DMeshLocation, to: DMeshLocation) -> Double {
        let lat1 = from.latitude * .pi / 180.0
        let lon1 = from.longitude * .pi / 180.0
        let lat2 = to.latitude * .pi / 180.0
        let lon2 = to.longitude * .pi / 180.0
        
        let dLat = lat2 - lat1
        let dLon = lon2 - lon1
        
        let a = sin(dLat / 2.0) * sin(dLat / 2.0) +
                cos(lat1) * cos(lat2) * sin(dLon / 2.0) * sin(dLon / 2.0)
        let c = 2.0 * atan2(sqrt(a), sqrt(1.0 - a))
        return earthRadiusMeters * c
    }
    
    /// Calculates geographic bearing (azimuth) from origin to target in degrees [0, 360)
    public static func bearing(from: DMeshLocation, to: DMeshLocation) -> Double {
        let lat1 = from.latitude * .pi / 180.0
        let lon1 = from.longitude * .pi / 180.0
        let lat2 = to.latitude * .pi / 180.0
        let lon2 = to.longitude * .pi / 180.0
        
        let dLon = lon2 - lon1
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let radians = atan2(y, x)
        let degrees = (radians * 180.0 / .pi + 360.0).truncatingRemainder(dividingBy: 360.0)
        return degrees
    }
    
    /// Computes dynamic geographic center (centroid) of a collection of locations
    public static func computeCentroid(of locations: [DMeshLocation]) -> DMeshLocation? {
        guard !locations.isEmpty else { return nil }
        var sumLat: Double = 0.0
        var sumLon: Double = 0.0
        var sumAlt: Double = 0.0
        var altCount: Double = 0.0
        
        for loc in locations {
            sumLat += loc.latitude
            sumLon += loc.longitude
            if let alt = loc.altitude {
                sumAlt += alt
                altCount += 1.0
            }
        }
        
        let count = Double(locations.count)
        return DMeshLocation(
            latitude: sumLat / count,
            longitude: sumLon / count,
            altitude: altCount > 0 ? (sumAlt / altCount) : nil,
            accuracy: locations.map(\.accuracy).reduce(0.0, +) / count,
            timestamp: Date()
        )
    }
}

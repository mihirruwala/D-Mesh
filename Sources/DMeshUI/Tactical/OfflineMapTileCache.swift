import Foundation
import CoreGraphics
import DMeshCore

#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#endif

/// Manages offline-first geographic map tiles using free & open-source OpenStreetMap data.
/// Complies with OSM Tile Usage Policy: caching, custom descriptive User-Agent, and attribution.
public final class OfflineMapTileCache: @unchecked Sendable {
    public static let shared = OfflineMapTileCache()
    
    public static let osmAttribution = "© OpenStreetMap contributors"
    
    private let cacheDirectory: URL
    private let session: URLSession
    private let lock = NSLock()
    private var memoryCache: [String: CGImage] = [:]
    
    public init() {
        let fileManager = FileManager.default
        let baseDir = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.cacheDirectory = baseDir.appendingPathComponent("DMesh_OSM_Tiles", isDirectory: true)
        
        try? fileManager.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
        
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = [
            "User-Agent": "DMesh-DisasterResilient-Rescue/1.0 (Emergency Response Mesh; contact: aryan@dmesh.local)"
        ]
        config.timeoutIntervalForRequest = 5.0
        config.requestCachePolicy = .returnCacheDataElseLoad
        self.session = URLSession(configuration: config)
    }
    
    // MARK: - Tile Calculations
    
    public struct TileCoordinate: Hashable, Sendable {
        public let zoom: Int
        public let x: Int
        public let y: Int
        
        public var key: String { "\(zoom)/\(x)/\(y)" }
    }
    
    public func tileCoordinate(for location: DMeshLocation, zoom: Int = 16) -> TileCoordinate {
        let n = Double(1 << zoom)
        let x = Int(floor((location.longitude + 180.0) / 360.0 * n))
        
        let latRad = location.latitude * .pi / 180.0
        let y = Int(floor((1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / .pi) / 2.0 * n))
        
        return TileCoordinate(zoom: zoom, x: max(0, x), y: max(0, y))
    }
    
    public func boundingBox(for tile: TileCoordinate) -> (minLat: Double, minLon: Double, maxLat: Double, maxLon: Double) {
        let n = Double(1 << tile.zoom)
        let minLon = Double(tile.x) / n * 360.0 - 180.0
        let maxLon = Double(tile.x + 1) / n * 360.0 - 180.0
        
        let lat1 = atan(sinh(.pi * (1.0 - 2.0 * Double(tile.y) / n))) * 180.0 / .pi
        let lat2 = atan(sinh(.pi * (1.0 - 2.0 * Double(tile.y + 1) / n))) * 180.0 / .pi
        
        return (minLat: min(lat1, lat2), minLon: minLon, maxLat: max(lat1, lat2), maxLon: maxLon)
    }
    
    // MARK: - Tile Retrieval (Offline First)
    
    /// Loads the tile for the given coordinate:
    /// 1. Memory cache
    /// 2. Disk cache
    /// 3. Network fetch (OSM) if online
    /// 4. Procedural tactical disaster grid fallback if completely offline
    public func loadTile(for tile: TileCoordinate, completion: @escaping (CGImage) -> Void) {
        lock.lock()
        if let cached = memoryCache[tile.key] {
            lock.unlock()
            completion(cached)
            return
        }
        lock.unlock()
        
        let tileFile = cacheDirectory.appendingPathComponent("\(tile.zoom)_\(tile.x)_\(tile.y).png")
        
        // 1. Check local offline disk
        if FileManager.default.fileExists(atPath: tileFile.path),
           let data = try? Data(contentsOf: tileFile),
           let cgImage = createCGImage(from: data) {
            storeInMemory(cgImage, for: tile.key)
            completion(cgImage)
            return
        }
        
        // 2. Fetch from OpenStreetMap (free tile server)
        guard let url = URL(string: "https://tile.openstreetmap.org/\(tile.zoom)/\(tile.x)/\(tile.y).png") else {
            let fallback = generateProceduralTacticalGrid(for: tile)
            completion(fallback)
            return
        }
        
        let task = session.dataTask(with: url) { [weak self] data, response, error in
            guard let self = self else { return }
            
            if let data = data, let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
               let cgImage = self.createCGImage(from: data) {
                // Save to local offline disk
                try? data.write(to: tileFile)
                self.storeInMemory(cgImage, for: tile.key)
                DispatchQueue.main.async {
                    completion(cgImage)
                }
            } else {
                // Completely offline / network failed: return clean tactical vector grid
                let fallback = self.generateProceduralTacticalGrid(for: tile)
                self.storeInMemory(fallback, for: tile.key)
                DispatchQueue.main.async {
                    completion(fallback)
                }
            }
        }
        task.resume()
    }
    
    // MARK: - Procedural Tactical Grid (Zero-Internet Disaster Fallback)
    
    /// Generates a military/tactical disaster grid with coordinates and coordinate ticks
    public func generateProceduralTacticalGrid(for tile: TileCoordinate) -> CGImage {
        let size = 256
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            fatalError("Failed to allocate CGContext for tactical tile")
        }
        
        // Dark military tactical terrain background
        context.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.09, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        
        // Subtle grid lines (every 32 pixels)
        context.setStrokeColor(CGColor(red: 0.12, green: 0.22, blue: 0.30, alpha: 0.6))
        context.setLineWidth(1.0)
        
        for i in stride(from: 0, through: size, by: 32) {
            context.move(to: CGPoint(x: i, y: 0))
            context.addLine(to: CGPoint(x: i, y: size))
            context.move(to: CGPoint(x: 0, y: i))
            context.addLine(to: CGPoint(x: size, y: i))
        }
        context.strokePath()
        
        // Major coordinate crosshairs (every 128 pixels)
        context.setStrokeColor(CGColor(red: 0.18, green: 0.45, blue: 0.60, alpha: 0.9))
        context.setLineWidth(1.5)
        
        context.move(to: CGPoint(x: 128, y: 0))
        context.addLine(to: CGPoint(x: 128, y: size))
        context.move(to: CGPoint(x: 0, y: 128))
        context.addLine(to: CGPoint(x: size, y: 128))
        context.strokePath()
        
        // Outer border
        context.setStrokeColor(CGColor(red: 0.15, green: 0.35, blue: 0.45, alpha: 0.8))
        context.setLineWidth(2.0)
        context.stroke(CGRect(x: 1, y: 1, width: size - 2, height: size - 2))
        
        return context.makeImage()!
    }
    
    private func storeInMemory(_ image: CGImage, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        memoryCache[key] = image
    }
    
    private func createCGImage(from data: Data) -> CGImage? {
        #if canImport(UIKit)
        return UIImage(data: data)?.cgImage
        #elseif canImport(AppKit)
        var rect = CGRect.zero
        return NSImage(data: data)?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #endif
    }
}

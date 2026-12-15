import Foundation

public enum DMeshNodeType: String, Codable, Sendable, CaseIterable {
    case survivor = "SURVIVOR"
    case relay = "RELAY"
    case rescueStation = "RESCUE_STATION"
}

public enum DMeshConnectionState: String, Codable, Sendable, CaseIterable {
    case disconnected = "DISCONNECTED"
    case connecting = "CONNECTING"
    case connected = "CONNECTED"
}

public struct DMeshNode: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var displayName: String
    public var nodeType: DMeshNodeType
    public var connectionState: DMeshConnectionState
    public var lastSeen: Date
    public var batteryLevel: Float? // 0.0 to 1.0, nil if unavailable
    public var transportType: String // e.g. "AWDL_P2P"
    
    public init(
        id: String,
        displayName: String,
        nodeType: DMeshNodeType = .survivor,
        connectionState: DMeshConnectionState = .disconnected,
        lastSeen: Date = Date(),
        batteryLevel: Float? = nil,
        transportType: String = "AWDL_P2P"
    ) {
        self.id = id
        self.displayName = displayName
        self.nodeType = nodeType
        self.connectionState = connectionState
        self.lastSeen = lastSeen
        self.batteryLevel = batteryLevel
        self.transportType = transportType
    }
    
    // MARK: - Persistent Device Identity
    private static let persistentNodeIdKey = "dmesh.device.nodeId"
    
    /// Loads or generates a persistent local node ID for physical devices.
    ///
    /// - Parameters:
    ///   - role: The device role (e.g., .survivor, .relay, or .rescueStation).
    ///   - userDefaults: The persistent defaults store (defaults to standard).
    /// - Returns: A persistent node identifier (e.g. "NODE-RESCUE" for rescueStation, or "NODE-XXXX" where XXXX is a persistent 4-character hex string).
    public static func loadOrCreatePersistentNodeId(
        for role: DMeshNodeType = .survivor,
        userDefaults: UserDefaults = .standard
    ) -> String {
        // Special case: Rescue Station always retains the dedicated NODE-RESCUE identity
        if role == .rescueStation {
            DMeshLogger.shared.identity("Local node ID: NODE-RESCUE")
            DMeshLogger.shared.identity("Role: \(role.rawValue)")
            return "NODE-RESCUE"
        }
        
        if let storedId = userDefaults.string(forKey: persistentNodeIdKey), !storedId.isEmpty {
            DMeshLogger.shared.identity("Local node ID: \(storedId)")
            DMeshLogger.shared.identity("Role: \(role.rawValue)")
            return storedId
        }
        
        // Generate a 4-character uppercase alphanumeric pseudo-anonymous suffix from UUID
        let rawSuffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(4).uppercased()
        let newId = "NODE-\(rawSuffix)"
        userDefaults.set(newId, forKey: persistentNodeIdKey)
        
        DMeshLogger.shared.identity("Local node ID: \(newId)")
        DMeshLogger.shared.identity("Role: \(role.rawValue)")
        return newId
    }
}

import Foundation

public enum DMeshMessageType: String, Codable, Sendable, CaseIterable {
    case sos = "SOS"
    case message = "MESSAGE"
    case ack = "ACK"
    case heartbeat = "HEARTBEAT"
    case routeUpdate = "ROUTE_UPDATE"
}

public enum DMeshPriority: String, Codable, Comparable, Sendable, CaseIterable {
    case routine = "ROUTINE"
    case urgent = "URGENT"
    case critical = "CRITICAL"
    
    private var sortRank: Int {
        switch self {
        case .routine: return 0
        case .urgent: return 1
        case .critical: return 2
        }
    }
    
    public static func < (lhs: DMeshPriority, rhs: DMeshPriority) -> Bool {
        return lhs.sortRank < rhs.sortRank
    }
}

public enum DMeshDeliveryStatus: String, Codable, Sendable, CaseIterable {
    case created = "CREATED"
    case queued = "QUEUED"
    case forwarded = "FORWARDED"
    case received = "RECEIVED"
    case delivered = "DELIVERED"
    case failed = "FAILED"
    case expired = "EXPIRED"
}

public struct DMeshLocation: Codable, Equatable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let altitude: Double?
    public let accuracy: Double
    public let timestamp: Date
    
    public init(
        latitude: Double,
        longitude: Double,
        altitude: Double? = nil,
        accuracy: Double,
        timestamp: Date = Date()
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.accuracy = accuracy
        self.timestamp = timestamp
    }
}

public struct DMeshPacket: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { messageId }
    
    public let messageId: String
    public let sourceNode: String
    public let destinationNode: String
    public let messageType: DMeshMessageType
    public let priority: DMeshPriority
    public let timestamp: Date
    public var ttl: Int
    public var hopCount: Int
    public let payload: String
    public let location: DMeshLocation?
    public var signature: String?
    /// On ACKs only: how many relays the original message passed through before reaching its destination.
    /// Optional so older builds (which don't send it) still decode, and older builds ignore it.
    public var deliveredHopCount: Int?
    
    public init(
        messageId: String = UUID().uuidString.prefix(8).uppercased(),
        sourceNode: String,
        destinationNode: String = "*",
        messageType: DMeshMessageType = .message,
        priority: DMeshPriority = .routine,
        timestamp: Date = Date(),
        ttl: Int = 8,
        hopCount: Int = 0,
        payload: String,
        location: DMeshLocation? = nil,
        signature: String? = nil,
        deliveredHopCount: Int? = nil
    ) {
        self.messageId = messageId
        self.sourceNode = sourceNode
        self.destinationNode = destinationNode
        self.messageType = messageType
        self.priority = priority
        self.timestamp = timestamp
        self.ttl = ttl
        self.hopCount = hopCount
        self.payload = payload
        self.location = location
        self.signature = signature
        self.deliveredHopCount = deliveredHopCount
    }
    
    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(self)
    }
    
    public static func decode(from data: Data) throws -> DMeshPacket {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(DMeshPacket.self, from: data)
    }
    
    public func isExpired() -> Bool {
        return ttl <= 0
    }
    
    public func decrementedTTL() -> DMeshPacket? {
        guard ttl > 1 else { return nil }
        var next = self
        next.ttl -= 1
        next.hopCount += 1
        return next
    }
    
    // MARK: - Route Advertisement Helpers
    
    public static func createRouteUpdate(
        sourceNode: String,
        routes: [DMeshRouteItem]
    ) throws -> DMeshPacket {
        let advertisement = DMeshRouteAdvertisement(advertisingNodeId: sourceNode, routes: routes)
        let jsonData = try JSONEncoder().encode(advertisement)
        let payloadString = String(data: jsonData, encoding: .utf8) ?? "{}"
        return DMeshPacket(
            messageId: UUID().uuidString.prefix(8).uppercased(),
            sourceNode: sourceNode,
            destinationNode: "*",
            messageType: .routeUpdate,
            priority: .routine,
            ttl: 1, // Route updates are link-local (1 hop)
            hopCount: 0,
            payload: payloadString
        )
    }
    
    public func decodeRouteAdvertisement() -> DMeshRouteAdvertisement? {
        guard messageType == .routeUpdate, let data = payload.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(DMeshRouteAdvertisement.self, from: data)
    }
}

/// A routable destination and hop distance entry in a route update packet
public struct DMeshRouteItem: Codable, Equatable, Hashable, Sendable {
    public let destinationId: String
    public let hopCount: Int
    
    public init(destinationId: String, hopCount: Int) {
        self.destinationId = destinationId
        self.hopCount = hopCount
    }
}

/// Control payload for ROUTE_UPDATE packets
public struct DMeshRouteAdvertisement: Codable, Equatable, Hashable, Sendable {
    public let advertisingNodeId: String
    public let routes: [DMeshRouteItem]
    
    public init(advertisingNodeId: String, routes: [DMeshRouteItem]) {
        self.advertisingNodeId = advertisingNodeId
        self.routes = routes
    }
}

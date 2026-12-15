import Foundation
import simd
import DMeshCore

/// Represents a participating node rendered in the 3D tactical environment
public struct TacticalNode: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var displayName: String
    public var nodeType: DMeshNodeType
    public var connectionState: DMeshConnectionState
    public var location: DMeshLocation?
    public var worldPosition: SIMD3<Float>
    public var lastSeen: Date
    public var batteryLevel: Float?
    public var isLocalNode: Bool
    public var isSOSOrigin: Bool
    public var packetsForwarded: Int
    public var packetsReceived: Int
    public var activeRoute: [String]?
    
    public init(
        id: String,
        displayName: String,
        nodeType: DMeshNodeType,
        connectionState: DMeshConnectionState,
        location: DMeshLocation? = nil,
        worldPosition: SIMD3<Float> = .zero,
        lastSeen: Date = Date(),
        batteryLevel: Float? = nil,
        isLocalNode: Bool = false,
        isSOSOrigin: Bool = false,
        packetsForwarded: Int = 0,
        packetsReceived: Int = 0,
        activeRoute: [String]? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.nodeType = nodeType
        self.connectionState = connectionState
        self.location = location
        self.worldPosition = worldPosition
        self.lastSeen = lastSeen
        self.batteryLevel = batteryLevel
        self.isLocalNode = isLocalNode
        self.isSOSOrigin = isSOSOrigin
        self.packetsForwarded = packetsForwarded
        self.packetsReceived = packetsReceived
        self.activeRoute = activeRoute
    }
}

/// Represents an active wireless/mesh communication link between two nodes
public struct TacticalLink: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(sourceNodeId)->\(targetNodeId)" }
    public let sourceNodeId: String
    public let targetNodeId: String
    public var sourcePosition: SIMD3<Float>
    public var targetPosition: SIMD3<Float>
    public var isActive: Bool
    public var isSOSPath: Bool
    public var hopIndex: Int
    
    public init(
        sourceNodeId: String,
        targetNodeId: String,
        sourcePosition: SIMD3<Float> = .zero,
        targetPosition: SIMD3<Float> = .zero,
        isActive: Bool = true,
        isSOSPath: Bool = false,
        hopIndex: Int = 0
    ) {
        self.sourceNodeId = sourceNodeId
        self.targetNodeId = targetNodeId
        self.sourcePosition = sourcePosition
        self.targetPosition = targetPosition
        self.isActive = isActive
        self.isSOSPath = isSOSPath
        self.hopIndex = hopIndex
    }
}

/// Represents a live emergency SOS event rendered in the 3D tactical command scene
public struct TacticalSOSEvent: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { messageId }
    public let messageId: String
    public let sourceNode: String
    public let destinationNode: String
    public let category: String
    public let details: String
    public let location: DMeshLocation
    public var scenePosition: SIMD3<Float>
    public var status: DMeshDeliveryStatus
    public var hopCount: Int
    public var ttl: Int
    public var timestamp: Date
    public var route: [String]
    
    public var isAcknowledged: Bool {
        return status == .delivered
    }
    
    public init(
        messageId: String,
        sourceNode: String,
        destinationNode: String = "NODE-RESCUE",
        category: String,
        details: String,
        location: DMeshLocation,
        scenePosition: SIMD3<Float> = .zero,
        status: DMeshDeliveryStatus = .created,
        hopCount: Int = 0,
        ttl: Int = 8,
        timestamp: Date = Date(),
        route: [String] = []
    ) {
        self.messageId = messageId
        self.sourceNode = sourceNode
        self.destinationNode = destinationNode
        self.category = category
        self.details = details
        self.location = location
        self.scenePosition = scenePosition
        self.status = status
        self.hopCount = hopCount
        self.ttl = ttl
        self.timestamp = timestamp
        self.route = route
    }
}

/// Camera mode for the tactical scene
public enum CameraFocusMode: String, CaseIterable, Sendable {
    case tacticalOverview = "OVERVIEW"
    case survivorFocus = "SURVIVOR"
    case rescueStation = "BASE_STATION"
    case freeOrbit = "FREE_ORBIT"
}

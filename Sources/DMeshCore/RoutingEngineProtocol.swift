import Foundation

public enum RouteState: String, Codable, Sendable {
    case active
    case stale
}

public struct RouteTableEntry: Equatable, Sendable {
    public let destinationId: String
    public let nextHop: DMeshNode
    public let hopCount: Int
    public var state: RouteState
    public var lastUpdated: Date
    
    public init(
        destinationId: String,
        nextHop: DMeshNode,
        hopCount: Int,
        state: RouteState = .active,
        lastUpdated: Date = Date()
    ) {
        self.destinationId = destinationId
        self.nextHop = nextHop
        self.hopCount = hopCount
        self.state = state
        self.lastUpdated = lastUpdated
    }
}

public protocol RoutingEngineProtocol: AnyObject {
    func updateTopology(source: DMeshNode, neighbors: [DMeshNode])
    func removeNode(_ node: DMeshNode)
    func nextHop(forDestination destinationId: String) -> DMeshNode?
    func allKnownRoutes() -> [String: [String]] // Destination -> Path of Node IDs
    func processRouteAdvertisement(_ advertisement: DMeshRouteAdvertisement, fromNeighbor neighbor: DMeshNode)
    func getRoutingTable() -> [String: RouteTableEntry]
    func invalidateRoutes(throughNeighbor neighbor: DMeshNode)
    func generateRouteAdvertisement(localNodeId: String) -> DMeshRouteAdvertisement
}

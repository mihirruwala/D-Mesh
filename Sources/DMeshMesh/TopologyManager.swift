import Foundation
import DMeshCore

public final class TopologyManager: @unchecked Sendable {
    private let lock = NSLock()
    // Node ID -> Set of Neighbor Node IDs
    private var adjacencyList: [String: Set<String>] = [:]
    // Node ID -> DMeshNode
    private var nodeRegistry: [String: DMeshNode] = [:]
    
    public init() {}
    
    public func registerLocalNode(_ node: DMeshNode) {
        lock.lock()
        defer { lock.unlock() }
        nodeRegistry[node.id] = node
        if adjacencyList[node.id] == nil {
            adjacencyList[node.id] = []
        }
    }
    
    public func updateDirectNeighbor(_ neighbor: DMeshNode, isConnected: Bool) {
        lock.lock()
        defer { lock.unlock() }
        
        nodeRegistry[neighbor.id] = neighbor
        if isConnected {
            var localNeighbors = adjacencyList["LOCAL"] ?? []
            localNeighbors.insert(neighbor.id)
            adjacencyList["LOCAL"] = localNeighbors
            
            var neighborAdj = adjacencyList[neighbor.id] ?? []
            neighborAdj.insert("LOCAL")
            adjacencyList[neighbor.id] = neighborAdj
        } else {
            adjacencyList["LOCAL"]?.remove(neighbor.id)
            adjacencyList[neighbor.id]?.remove("LOCAL")
        }
    }
    
    public func updateTopology(source: DMeshNode, neighbors: [DMeshNode]) {
        lock.lock()
        defer { lock.unlock() }
        
        nodeRegistry[source.id] = source
        var neighborIds = Set<String>()
        for n in neighbors {
            nodeRegistry[n.id] = n
            neighborIds.insert(n.id)
        }
        adjacencyList[source.id] = neighborIds
        
        DMeshLogger.shared.routing("Topology updated: Node \(source.id) reports \(neighbors.count) neighbors")
    }
    
    public func removeNode(_ node: DMeshNode) {
        lock.lock()
        defer { lock.unlock() }
        
        adjacencyList.removeValue(forKey: node.id)
        for key in adjacencyList.keys {
            adjacencyList[key]?.remove(node.id)
        }
        nodeRegistry.removeValue(forKey: node.id)
        DMeshLogger.shared.routing("Removed node \(node.id) from topology")
    }
    
    public func getDirectNeighbors() -> [DMeshNode] {
        lock.lock()
        defer { lock.unlock() }
        let directIds = adjacencyList["LOCAL"] ?? []
        return directIds.compactMap { nodeRegistry[$0] }
    }
    
    public func getNode(id: String) -> DMeshNode? {
        lock.lock()
        defer { lock.unlock() }
        return nodeRegistry[id]
    }
    
    public func getAdjacencyList() -> [String: Set<String>] {
        lock.lock()
        defer { lock.unlock() }
        return adjacencyList
    }
}

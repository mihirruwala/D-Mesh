import Foundation
import DMeshCore

public final class RoutingEngine: RoutingEngineProtocol, @unchecked Sendable {
    private let topologyManager: TopologyManager
    private let lock = NSLock()
    private var routingTable: [String: RouteTableEntry] = [:]
    
    // Developer Network Test: Forced Relay Mode
    public var isForcedRelayEnabled: Bool = false
    public var forcedRelayNodeId: String = "NODE-B3F1"
    
    public init(topologyManager: TopologyManager) {
        self.topologyManager = topologyManager
    }
    
    public func updateTopology(source: DMeshNode, neighbors: [DMeshNode]) {
        lock.lock()
        topologyManager.updateTopology(source: source, neighbors: neighbors)
        lock.unlock()
        recomputeBFSRoutes()
    }
    
    public func updateDirectNeighbor(_ neighbor: DMeshNode, isConnected: Bool) {
        lock.lock()
        defer { lock.unlock() }
        
        topologyManager.updateDirectNeighbor(neighbor, isConnected: isConnected)
        
        if isConnected {
            routingTable[neighbor.id] = RouteTableEntry(
                destinationId: neighbor.id,
                nextHop: neighbor,
                hopCount: 1,
                state: .active,
                lastUpdated: Date()
            )
            DMeshLogger.shared.routing("[ROUTE] Discovered route to \(neighbor.id) via \(neighbor.id) (metric: 1 hops)")
        } else {
            invalidateRoutesLocked(throughNeighbor: neighbor)
        }
    }
    
    public func removeNode(_ node: DMeshNode) {
        lock.lock()
        defer { lock.unlock() }
        
        topologyManager.removeNode(node)
        invalidateRoutesLocked(throughNeighbor: node)
        routingTable.removeValue(forKey: node.id)
    }
    
    public func invalidateRoutes(throughNeighbor neighbor: DMeshNode) {
        lock.lock()
        defer { lock.unlock() }
        invalidateRoutesLocked(throughNeighbor: neighbor)
    }
    
    private func invalidateRoutesLocked(throughNeighbor neighbor: DMeshNode) {
        let matchingDestinations = routingTable.filter { $0.value.nextHop.id == neighbor.id }.keys
        for dest in matchingDestinations {
            routingTable.removeValue(forKey: dest)
            DMeshLogger.shared.routing("[ROUTE] Invalidated route to \(dest) via disconnected neighbor \(neighbor.id)")
        }
    }
    
    public func processRouteAdvertisement(_ advertisement: DMeshRouteAdvertisement, fromNeighbor neighbor: DMeshNode) {
        lock.lock()
        defer { lock.unlock() }
        
        // Ensure neighbor is registered as a direct route
        if routingTable[neighbor.id] == nil {
            routingTable[neighbor.id] = RouteTableEntry(
                destinationId: neighbor.id,
                nextHop: neighbor,
                hopCount: 1,
                state: .active,
                lastUpdated: Date()
            )
            DMeshLogger.shared.routing("[ROUTE] Discovered route to \(neighbor.id) via \(neighbor.id) (metric: 1 hops)")
        }
        
        for item in advertisement.routes {
            // Split-horizon check: do not route back to the advertising neighbor or self
            guard item.destinationId != neighbor.id && item.destinationId != "LOCAL" else {
                continue
            }
            
            let newMetric = item.hopCount + 1
            guard newMetric < 16 else { continue } // Max hop count guard
            
            if let existing = routingTable[item.destinationId] {
                if existing.state == .stale || newMetric < existing.hopCount || existing.nextHop.id == neighbor.id {
                    routingTable[item.destinationId] = RouteTableEntry(
                        destinationId: item.destinationId,
                        nextHop: neighbor,
                        hopCount: newMetric,
                        state: .active,
                        lastUpdated: Date()
                    )
                    DMeshLogger.shared.routing("[ROUTE] Discovered route to \(item.destinationId) via \(neighbor.id) (metric: \(newMetric) hops)")
                }
            } else {
                routingTable[item.destinationId] = RouteTableEntry(
                    destinationId: item.destinationId,
                    nextHop: neighbor,
                    hopCount: newMetric,
                    state: .active,
                    lastUpdated: Date()
                )
                DMeshLogger.shared.routing("[ROUTE] Discovered route to \(item.destinationId) via \(neighbor.id) (metric: \(newMetric) hops)")
            }
        }
    }
    
    public func generateRouteAdvertisement(localNodeId: String) -> DMeshRouteAdvertisement {
        lock.lock()
        defer { lock.unlock() }
        
        var items: [DMeshRouteItem] = [
            DMeshRouteItem(destinationId: localNodeId, hopCount: 0)
        ]
        
        for (dest, entry) in routingTable where entry.state == .active && dest != localNodeId {
            items.append(DMeshRouteItem(destinationId: dest, hopCount: entry.hopCount))
        }
        
        return DMeshRouteAdvertisement(advertisingNodeId: localNodeId, routes: items)
    }
    
    public func getRoutingTable() -> [String: RouteTableEntry] {
        lock.lock()
        defer { lock.unlock() }
        return routingTable.filter { $0.value.state == .active }
    }
    
    public func nextHop(forDestination destinationId: String) -> DMeshNode? {
        lock.lock()
        defer { lock.unlock() }
        
        let direct = topologyManager.getDirectNeighbors()
        
        // 0. Developer Forced Relay Check:
        // When forced relay is active and the destination is NODE-RESCUE, check if the designated relay is connected
        if isForcedRelayEnabled && destinationId == "NODE-RESCUE" {
            if let relayNode = direct.first(where: { $0.id == forcedRelayNodeId }) {
                DMeshLogger.shared.routing("[ROUTING] [TEST] Forced relay active: routing toward NODE-RESCUE via \(relayNode.id)")
                return relayNode
            } else {
                DMeshLogger.shared.routing("[ROUTING] [TEST] Forced relay active but relay node \(forcedRelayNodeId) is not connected")
                return nil
            }
        }
        
        // 1. Direct neighbor check
        if let directMatch = direct.first(where: { $0.id == destinationId }) {
            return directMatch
        }
        
        // 2. Active routing table check
        if let entry = routingTable[destinationId], entry.state == .active {
            return entry.nextHop
        }
        
        // 3. Fallback to BFS Shortest Path from "LOCAL"
        let adj = topologyManager.getAdjacencyList()
        var queue: [String] = ["LOCAL"]
        var visited: Set<String> = ["LOCAL"]
        var parentMap: [String: String] = [:]
        
        var found = false
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if current == destinationId {
                found = true
                break
            }
            
            for neighbor in adj[current] ?? [] {
                if !visited.contains(neighbor) {
                    visited.insert(neighbor)
                    parentMap[neighbor] = current
                    queue.append(neighbor)
                }
            }
        }
        
        guard found else { return nil }
        
        var curr = destinationId
        var path: [String] = []
        while curr != "LOCAL" {
            path.append(curr)
            guard let parent = parentMap[curr] else { break }
            curr = parent
        }
        
        guard let firstHopId = path.last, let nextNode = topologyManager.getNode(id: firstHopId) else {
            return nil
        }
        
        // Cache found route
        routingTable[destinationId] = RouteTableEntry(
            destinationId: destinationId,
            nextHop: nextNode,
            hopCount: path.count,
            state: .active,
            lastUpdated: Date()
        )
        return nextNode
    }
    
    public func allKnownRoutes() -> [String: [String]] {
        lock.lock()
        defer { lock.unlock() }
        
        var routes: [String: [String]] = [:]
        
        // Routes from routing table
        for (dest, entry) in routingTable where entry.state == .active {
            if entry.nextHop.id == dest {
                routes[dest] = [dest]
            } else {
                routes[dest] = [entry.nextHop.id, dest]
            }
        }
        
        // Augment with BFS paths
        let adj = topologyManager.getAdjacencyList()
        for destinationId in adj.keys where destinationId != "LOCAL" {
            var queue: [String] = ["LOCAL"]
            var visited: Set<String> = ["LOCAL"]
            var parentMap: [String: String] = [:]
            var found = false
            
            while !queue.isEmpty {
                let current = queue.removeFirst()
                if current == destinationId {
                    found = true
                    break
                }
                for neighbor in adj[current] ?? [] {
                    if !visited.contains(neighbor) {
                        visited.insert(neighbor)
                        parentMap[neighbor] = current
                        queue.append(neighbor)
                    }
                }
            }
            
            if found {
                var curr = destinationId
                var path: [String] = []
                while curr != "LOCAL" {
                    path.append(curr)
                    guard let parent = parentMap[curr] else { break }
                    curr = parent
                }
                routes[destinationId] = path.reversed()
            }
        }
        
        // Developer Forced Relay Override for known routes
        if isForcedRelayEnabled {
            let direct = topologyManager.getDirectNeighbors()
            if direct.contains(where: { $0.id == forcedRelayNodeId }) {
                routes["NODE-RESCUE"] = [forcedRelayNodeId, "NODE-RESCUE"]
            } else {
                routes.removeValue(forKey: "NODE-RESCUE")
            }
        }
        
        return routes
    }
    
    private func recomputeBFSRoutes() {
        lock.lock()
        defer { lock.unlock() }
        
        let adj = topologyManager.getAdjacencyList()
        for destinationId in adj.keys where destinationId != "LOCAL" {
            var queue: [String] = ["LOCAL"]
            var visited: Set<String> = ["LOCAL"]
            var parentMap: [String: String] = [:]
            var found = false
            
            while !queue.isEmpty {
                let current = queue.removeFirst()
                if current == destinationId {
                    found = true
                    break
                }
                for neighbor in adj[current] ?? [] {
                    if !visited.contains(neighbor) {
                        visited.insert(neighbor)
                        parentMap[neighbor] = current
                        queue.append(neighbor)
                    }
                }
            }
            
            if found {
                var curr = destinationId
                var path: [String] = []
                while curr != "LOCAL" {
                    path.append(curr)
                    guard let parent = parentMap[curr] else { break }
                    curr = parent
                }
                if let firstHopId = path.last, let nextNode = topologyManager.getNode(id: firstHopId) {
                    routingTable[destinationId] = RouteTableEntry(
                        destinationId: destinationId,
                        nextHop: nextNode,
                        hopCount: path.count,
                        state: .active,
                        lastUpdated: Date()
                    )
                }
            }
        }
    }
}

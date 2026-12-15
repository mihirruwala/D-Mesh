import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum RouteRecoverySimulationRunner {
    public struct SimulationResult {
        public let initialRoute: Bool
        public let initialDelivery: Bool
        public let linkFailure: Bool
        public let oldRouteInvalidated: Bool
        public let nodeRestored: Bool
        public let routeRediscovered: Bool
        public let postRecoveryDelivery: Bool
        public let postRecoveryACK: Bool
        public let isSuccess: Bool
    }
    
    public static func run(silent: Bool = false) -> SimulationResult {
        let registry = InMemoryNetworkRegistry()
        
        let nodeA = DMeshNode(
            id: "NODE-A",
            displayName: "Simulated Survivor A",
            nodeType: .survivor,
            connectionState: .connected,
            batteryLevel: 0.95,
            transportType: "SIMULATED_IN_MEMORY"
        )
        
        let nodeB = DMeshNode(
            id: "NODE-B",
            displayName: "Simulated Relay B",
            nodeType: .relay,
            connectionState: .connected,
            batteryLevel: 0.88,
            transportType: "SIMULATED_IN_MEMORY"
        )
        
        let nodeRescue = DMeshNode(
            id: "NODE-RESCUE",
            displayName: "Simulated Rescue Station",
            nodeType: .rescueStation,
            connectionState: .connected,
            batteryLevel: 1.0,
            transportType: "SIMULATED_IN_MEMORY"
        )
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_rr_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_rr_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_rr_R_\(UUID().uuidString)")
        
        defer {
            try? FileManager.default.removeItem(at: tempDirA)
            try? FileManager.default.removeItem(at: tempDirB)
            try? FileManager.default.removeItem(at: tempDirR)
        }
        
        let transportA = InMemoryTransport(localNode: nodeA, network: registry)
        let transportB = InMemoryTransport(localNode: nodeB, network: registry)
        let transportRescue = InMemoryTransport(localNode: nodeRescue, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: transportA, storageDirectory: tempDirA)
        let engineB = MeshEngine(localNode: nodeB, transport: transportB, storageDirectory: tempDirB)
        let engineRescue = MeshEngine(localNode: nodeRescue, transport: transportRescue, storageDirectory: tempDirR)
        
        try! engineA.start()
        try! engineB.start()
        try! engineRescue.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineRescue.stop()
        }
        
        // Initial topology: A <-> B <-> RESCUE
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        engineRescue.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        let adBtoA = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]
        )
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        let adBtoR = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)]
        )
        engineRescue.routingEngine.processRouteAdvertisement(adBtoR, fromNeighbor: nodeB)
        
        var rescueDeliveredPackets: [DMeshPacket] = []
        let rescueLock = NSLock()
        engineRescue.onPacketReceived = { packet in
            rescueLock.lock()
            rescueDeliveredPackets.append(packet)
            rescueLock.unlock()
        }
        
        if !silent {
            print("""
===============================================================
D-MESH ROUTE RECOVERY EVALUATION
===============================================================

TOPOLOGY:
NODE-A ↔ NODE-B ↔ NODE-RESCUE
""")
        }
        
        // PHASE 1: Initial Route & Delivery
        let initialNextHop = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let initialRouteValid = (initialNextHop?.id == "NODE-B")
        
        let initialPacket = try! engineA.send(
            payload: "[INITIAL] SOS before failure",
            destination: "NODE-RESCUE",
            messageType: .sos,
            priority: .critical
        )
        
        Thread.sleep(forTimeInterval: 0.15)
        
        rescueLock.lock()
        let initialDelivered = rescueDeliveredPackets.contains { $0.messageId == initialPacket.messageId }
        rescueLock.unlock()
        
        let initialRecord = engineA.messageStore.getRecord(messageId: initialPacket.messageId)
        let initialDeliverySuccess = initialDelivered && (initialRecord?.status == .delivered)
        
        // PHASE 2: Disconnect NODE-B and verify route invalidation
        registry.removeLink(between: "NODE-A", and: "NODE-B")
        registry.removeLink(between: "NODE-B", and: "NODE-RESCUE")
        engineB.stop()
        
        let linkFailureDetected = !transportA.connectedPeers.contains { $0.id == "NODE-B" }
        let nextHopAfterFailure = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let oldRouteInvalidated = (nextHopAfterFailure == nil)
        
        // PHASE 3: Restore NODE-B and reconnect links
        try! engineB.start()
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        let nodeRestored = transportA.connectedPeers.contains { $0.id == "NODE-B" }
        
        // PHASE 4: Route re-discovery / route advertisements
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        engineRescue.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        let recoveryAdBtoA = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]
        )
        engineA.routingEngine.processRouteAdvertisement(recoveryAdBtoA, fromNeighbor: nodeB)
        
        let recoveryAdBtoR = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)]
        )
        engineRescue.routingEngine.processRouteAdvertisement(recoveryAdBtoR, fromNeighbor: nodeB)
        
        let recoveredNextHop = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let routeRediscovered = (recoveredNextHop?.id == "NODE-B")
        
        // PHASE 5: Post-recovery SOS dispatch & ACK verification
        let postRecoveryPacket = try! engineA.send(
            payload: "[POST-RECOVERY] SOS after network restoration",
            destination: "NODE-RESCUE",
            messageType: .sos,
            priority: .critical
        )
        
        Thread.sleep(forTimeInterval: 0.15)
        
        rescueLock.lock()
        let postRecoveryDelivered = rescueDeliveredPackets.contains { $0.messageId == postRecoveryPacket.messageId }
        rescueLock.unlock()
        
        let postRecoveryRecord = engineA.messageStore.getRecord(messageId: postRecoveryPacket.messageId)
        let postRecoveryACK = (postRecoveryRecord?.status == .delivered)
        
        let isSuccess = initialRouteValid && initialDeliverySuccess && linkFailureDetected && oldRouteInvalidated && nodeRestored && routeRediscovered && postRecoveryDelivered && postRecoveryACK
        
        if !silent {
            print("""
---------------------------------------------------------------
PHASE 1: INITIAL BASELINE
Next Hop to RESCUE: \(initialNextHop?.id ?? "NONE")
Initial Delivery: \(initialDeliverySuccess ? "PASS" : "FAIL")

PHASE 2: LINK FAILURE SIMULATION
Link Failure Detected: \(linkFailureDetected ? "PASS" : "FAIL")
Old Route to RESCUE: \(nextHopAfterFailure == nil ? "INVALIDATED" : "STILL ACTIVE")

PHASE 3 & 4: RECOVERY & RE-DISCOVERY
Node/Links Restored: \(nodeRestored ? "PASS" : "FAIL")
Next Hop Re-discovered: \(recoveredNextHop?.id ?? "NONE")

PHASE 5: POST-RECOVERY DISPATCH
Packet ID: \(postRecoveryPacket.messageId)
Delivery to RESCUE: \(postRecoveryDelivered ? "PASS" : "FAIL")
ACK to NODE-A: \(postRecoveryACK ? "PASS" : "FAIL")
---------------------------------------------------------------
===============================================================
EVALUATION SUMMARY
===============================================================
INITIAL ROUTE: \(initialRouteValid ? "PASS" : "FAIL")
INITIAL DELIVERY: \(initialDeliverySuccess ? "PASS" : "FAIL")
LINK FAILURE: \(linkFailureDetected ? "PASS" : "FAIL")
OLD ROUTE INVALIDATED: \(oldRouteInvalidated ? "PASS" : "FAIL")
NODE/LINK RESTORED: \(nodeRestored ? "PASS" : "FAIL")
ROUTE RE-DISCOVERED: \(routeRediscovered ? "PASS" : "FAIL")
POST-RECOVERY DELIVERY: \(postRecoveryDelivered ? "PASS" : "FAIL")
POST-RECOVERY ACK: \(postRecoveryACK ? "PASS" : "FAIL")
RESULT: \(isSuccess ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        return SimulationResult(
            initialRoute: initialRouteValid,
            initialDelivery: initialDeliverySuccess,
            linkFailure: linkFailureDetected,
            oldRouteInvalidated: oldRouteInvalidated,
            nodeRestored: nodeRestored,
            routeRediscovered: routeRediscovered,
            postRecoveryDelivery: postRecoveryDelivered,
            postRecoveryACK: postRecoveryACK,
            isSuccess: isSuccess
        )
    }
}

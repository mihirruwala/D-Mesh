import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum LinkFailureSimulationRunner {
    public struct SimulationResult {
        public let initialRouteDiscovered: Bool
        public let baselineDeliverySuccess: Bool
        public let linkFailureDetected: Bool
        public let routeInvalidated: Bool
        public let postFailureDelivered: Bool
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
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_lf_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_lf_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_lf_R_\(UUID().uuidString)")
        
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
        
        // Initial linear topology: A <-> B <-> RESCUE
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        engineRescue.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        // Route advertisements: B advertises RESCUE to A, and A to RESCUE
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
D-MESH LINK FAILURE EVALUATION
===============================================================

TOPOLOGY:
NODE-A ↔ NODE-B ↔ NODE-RESCUE
""")
        }
        
        // PHASE 1: Verify Initial Route
        let initialNextHop = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let initialRouteValid = (initialNextHop?.id == "NODE-B")
        
        // PHASE 2: Send baseline SOS from A to RESCUE
        let baselinePacket: DMeshPacket
        do {
            baselinePacket = try engineA.send(
                payload: "[BASELINE] Active Link SOS",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical
            )
        } catch {
            fatalError("Failed to send baseline SOS: \(error)")
        }
        
        Thread.sleep(forTimeInterval: 0.15)
        
        rescueLock.lock()
        let baselineDelivered = rescueDeliveredPackets.contains { $0.messageId == baselinePacket.messageId }
        rescueLock.unlock()
        
        let baselineRecord = engineA.messageStore.getRecord(messageId: baselinePacket.messageId)
        let baselineACKed = (baselineRecord?.status == .delivered)
        let baselineSuccess = baselineDelivered && baselineACKed
        
        if !silent {
            print("---------------------------------------------------------------")
            print("PHASE 1 & 2: BASELINE MULTI-HOP DELIVERY")
            print("Packet ID: \(baselinePacket.messageId)")
            print("Initial Next Hop for RESCUE: \(initialNextHop?.id ?? "NONE")")
            print("Baseline Delivery: \(baselineDelivered ? "DELIVERED" : "FAILED")")
            print("Baseline ACK Status: \(baselineACKed ? "CONFIRMED" : "UNCONFIRMED")")
            print("---------------------------------------------------------------")
        }
        
        // PHASE 3: Simulate Link Failure / NODE-B Disconnect
        // 1. Remove virtual links in registry (this automatically simulates peer disconnects on A and RESCUE)
        registry.removeLink(between: "NODE-A", and: "NODE-B")
        registry.removeLink(between: "NODE-B", and: "NODE-RESCUE")
        
        // 2. Stop NODE-B's engine
        engineB.stop()
        
        let linkFailureDetected = !transportA.connectedPeers.contains { $0.id == "NODE-B" }
        
        // PHASE 4: Verify route invalidation
        let postFailureNextHop = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let routeInvalidated = (postFailureNextHop == nil)
        
        if !silent {
            print("PHASE 3 & 4: SIMULATING LINK FAILURE (NODE-B OFFLINE)")
            print("Link to NODE-B Connected: \(linkFailureDetected ? "NO (DISCONNECTED)" : "YES")")
            print("Next Hop to RESCUE after Failure: \(postFailureNextHop?.id ?? "NONE (INVALIDATED)")")
            print("---------------------------------------------------------------")
        }
        
        // PHASE 5: Send Post-Failure SOS from A to RESCUE
        let postFailurePacket: DMeshPacket
        do {
            postFailurePacket = try engineA.send(
                payload: "[POST-FAILURE] SOS during link outage",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical
            )
        } catch {
            fatalError("Failed to dispatch post-failure SOS: \(error)")
        }
        
        Thread.sleep(forTimeInterval: 0.15)
        
        rescueLock.lock()
        let postFailureDelivered = rescueDeliveredPackets.contains { $0.messageId == postFailurePacket.messageId }
        rescueLock.unlock()
        
        let postFailureRecord = engineA.messageStore.getRecord(messageId: postFailurePacket.messageId)
        let isStoredInQueue = (postFailureRecord?.status == .queued)
        
        if !silent {
            print("PHASE 5: DISPATCH DURING LINK FAILURE")
            print("Packet ID: \(postFailurePacket.messageId)")
            print("Delivered to RESCUE: \(postFailureDelivered ? "YES (FAIL)" : "NO")")
            print("Local Message Status: \(postFailureRecord?.status.rawValue ?? "UNKNOWN") (Queued: \(isStoredInQueue))")
            print("""
===============================================================
EVALUATION SUMMARY
===============================================================
INITIAL ROUTE: \(initialRouteValid ? "PASS" : "FAIL")
BASELINE DELIVERY: \(baselineSuccess ? "PASS" : "FAIL")
LINK FAILURE DETECTED: \(linkFailureDetected ? "PASS" : "FAIL")
ROUTE INVALIDATED: \(routeInvalidated ? "PASS" : "FAIL")
POST-FAILURE DELIVERY: \(postFailureDelivered ? "DELIVERED (FAIL)" : "NOT DELIVERED")
RESULT: \((initialRouteValid && baselineSuccess && linkFailureDetected && routeInvalidated && !postFailureDelivered) ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        let isSuccess = initialRouteValid && baselineSuccess && linkFailureDetected && routeInvalidated && !postFailureDelivered
        
        return SimulationResult(
            initialRouteDiscovered: initialRouteValid,
            baselineDeliverySuccess: baselineSuccess,
            linkFailureDetected: linkFailureDetected,
            routeInvalidated: routeInvalidated,
            postFailureDelivered: postFailureDelivered,
            isSuccess: isSuccess
        )
    }
}

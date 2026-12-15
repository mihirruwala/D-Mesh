import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum StoreAndForwardSimulationRunner {
    public struct SimulationResult {
        public let noRouteConfirmed: Bool
        public let packetStored: Bool
        public let notDeliveredWhileOffline: Bool
        public let routeRestored: Bool
        public let queuedPacketForwarded: Bool
        public let rescueDelivery: Bool
        public let ackConfirmed: Bool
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
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_sf_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_sf_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_sf_R_\(UUID().uuidString)")
        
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
        
        // Start engine A only in Phase 1; keep Rescue offline
        try! engineA.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineRescue.stop()
        }
        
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
D-MESH STORE-AND-FORWARD EVALUATION
===============================================================

TOPOLOGY:
NODE-A ↔ NODE-B ↔ NODE-RESCUE
""")
        }
        
        // PHASE 1: Verify A has no route to Rescue
        let nextHopBefore = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let noRouteConfirmed = (nextHopBefore == nil)
        
        // PHASE 2: Dispatch SOS while no route exists
        let queuedPacket: DMeshPacket
        do {
            queuedPacket = try engineA.send(
                payload: "[STORE-FORWARD] SOS queued without route",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical
            )
        } catch {
            fatalError("Failed to initiate send: \(error)")
        }
        
        Thread.sleep(forTimeInterval: 0.15)
        
        let recordBefore = engineA.messageStore.getRecord(messageId: queuedPacket.messageId)
        let pendingInStore = engineA.messageStore.pendingMessages().contains { $0.packet.messageId == queuedPacket.messageId }
        let packetStored = (recordBefore?.status == .queued) && pendingInStore
        
        rescueLock.lock()
        let notDeliveredWhileOffline = !rescueDeliveredPackets.contains { $0.messageId == queuedPacket.messageId }
        rescueLock.unlock()
        
        if !silent {
            print("""
---------------------------------------------------------------
PHASE 1 & 2: ROUTE UNAVAILABLE / MESSAGE STORED
Destination: NODE-RESCUE
Active Route to Destination: \(nextHopBefore?.id ?? "NONE")
Packet ID: \(queuedPacket.messageId)
Local Message Status: \(recordBefore?.status.rawValue ?? "UNKNOWN") (Queued in StoreAndForward: \(packetStored))
Delivered to RESCUE while Offline: \(notDeliveredWhileOffline ? "NO (RETAINED LOCALLY)" : "YES")
---------------------------------------------------------------
""")
        }
        
        // PHASE 3: Restore Route & Connect Topology (A <-> B <-> RESCUE)
        try! engineB.start()
        try! engineRescue.start()
        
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
        
        let nextHopAfter = engineA.routingEngine.nextHop(forDestination: "NODE-RESCUE")
        let routeRestored = (nextHopAfter?.id == "NODE-B")
        
        // PHASE 4: Drain Store-and-Forward queue
        engineA.flushQueuedMessages()
        
        Thread.sleep(forTimeInterval: 0.15)
        
        rescueLock.lock()
        let rescueDelivery = rescueDeliveredPackets.contains { $0.messageId == queuedPacket.messageId }
        rescueLock.unlock()
        
        let recordAfter = engineA.messageStore.getRecord(messageId: queuedPacket.messageId)
        let ackConfirmed = (recordAfter?.status == .delivered)
        let queuedPacketForwarded = (recordAfter?.status == .forwarded || recordAfter?.status == .delivered)
        
        let isSuccess = noRouteConfirmed && packetStored && notDeliveredWhileOffline && routeRestored && queuedPacketForwarded && rescueDelivery && ackConfirmed
        
        if !silent {
            print("""
---------------------------------------------------------------
PHASE 3 & 4: ROUTE RESTORATION & QUEUE DRAIN
Route Restored Next Hop: \(nextHopAfter?.id ?? "NONE")
Drain Triggered: engineA.flushQueuedMessages()
Delivered to RESCUE: \(rescueDelivery ? "PASS" : "FAIL")
ACK Returned to Originator: \(ackConfirmed ? "PASS" : "FAIL")
Final Message Status: \(recordAfter?.status.rawValue ?? "UNKNOWN")
---------------------------------------------------------------
===============================================================
EVALUATION SUMMARY
===============================================================
NO ROUTE: \(noRouteConfirmed ? "PASS" : "FAIL")
PACKET STORED: \(packetStored ? "PASS" : "FAIL")
NOT DELIVERED WHILE OFFLINE: \(notDeliveredWhileOffline ? "PASS" : "FAIL")
ROUTE RESTORED: \(routeRestored ? "PASS" : "FAIL")
QUEUED PACKET FORWARDED: \(queuedPacketForwarded ? "PASS" : "FAIL")
RESCUE DELIVERY: \(rescueDelivery ? "PASS" : "FAIL")
ACK: \(ackConfirmed ? "PASS" : "FAIL")
RESULT: \(isSuccess ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        return SimulationResult(
            noRouteConfirmed: noRouteConfirmed,
            packetStored: packetStored,
            notDeliveredWhileOffline: notDeliveredWhileOffline,
            routeRestored: routeRestored,
            queuedPacketForwarded: queuedPacketForwarded,
            rescueDelivery: rescueDelivery,
            ackConfirmed: ackConfirmed,
            isSuccess: isSuccess
        )
    }
}

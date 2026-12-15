import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum TTLSimulationRunner {
    public struct SimulationResult {
        public let packetId: String
        public let initialTtl: Int
        public let dropNodeId: String
        public let isDroppedAsExpected: Bool
        public let rescueReceived: Bool
        public let ackGenerated: Bool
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
        
        let nodeC = DMeshNode(
            id: "NODE-C",
            displayName: "Simulated Relay C",
            nodeType: .relay,
            connectionState: .connected,
            batteryLevel: 0.82,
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
        
        // Ephemeral storage directories for clean isolated state
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_ttl_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_ttl_B_\(UUID().uuidString)")
        let tempDirC = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_ttl_C_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_ttl_R_\(UUID().uuidString)")
        
        defer {
            try? FileManager.default.removeItem(at: tempDirA)
            try? FileManager.default.removeItem(at: tempDirB)
            try? FileManager.default.removeItem(at: tempDirC)
            try? FileManager.default.removeItem(at: tempDirR)
        }
        
        let transportA = InMemoryTransport(localNode: nodeA, network: registry)
        let transportB = InMemoryTransport(localNode: nodeB, network: registry)
        let transportC = InMemoryTransport(localNode: nodeC, network: registry)
        let transportRescue = InMemoryTransport(localNode: nodeRescue, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: transportA, storageDirectory: tempDirA)
        let engineB = MeshEngine(localNode: nodeB, transport: transportB, storageDirectory: tempDirB)
        let engineC = MeshEngine(localNode: nodeC, transport: transportC, storageDirectory: tempDirC)
        let engineRescue = MeshEngine(localNode: nodeRescue, transport: transportRescue, storageDirectory: tempDirR)
        
        // Start engines
        try! engineA.start()
        try! engineB.start()
        try! engineC.start()
        try! engineRescue.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineC.stop()
            engineRescue.stop()
        }
        
        // Linear topology links ONLY: A <-> B <-> C <-> RESCUE
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-C")
        registry.addLink(between: "NODE-C", and: "NODE-RESCUE")
        
        // Direct neighbors
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        engineC.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineC.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        
        engineRescue.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        // Propagate routes toward RESCUE
        let adCtoB = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-C",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]
        )
        engineB.routingEngine.processRouteAdvertisement(adCtoB, fromNeighbor: nodeC)
        
        let adBtoA = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)]
        )
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        var packetDeliveredAtRescue = false
        engineRescue.onPacketReceived = { _ in
            packetDeliveredAtRescue = true
        }
        
        // Track transport events
        var capturedTransfers: [(sender: String, recipient: String, packet: DMeshPacket)] = []
        let transferLock = NSLock()
        
        registry.onPacketTransferred = { sender, recipient, data in
            if let packet = try? DMeshPacket.decode(from: data) {
                transferLock.lock()
                capturedTransfers.append((sender, recipient, packet))
                transferLock.unlock()
            }
        }
        
        if !silent {
            print("""
===============================================================
D-MESH TTL EXPIRATION EVALUATION
===============================================================

TOPOLOGY:
NODE-A → NODE-B → NODE-C → NODE-RESCUE

INITIAL TTL: 2
""")
        }
        
        // Send real SOS from Node A destined for NODE-RESCUE with TTL = 2
        let sentPacket: DMeshPacket
        do {
            sentPacket = try engineA.send(
                payload: "[TTL EVALUATION] Expiring packet test",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical,
                ttl: 2
            )
        } catch {
            fatalError("Failed to dispatch TTL simulation packet: \(error.localizedDescription)")
        }
        
        if !silent {
            print("""
---------------------------------------------------------------
[SEND] NODE-A → NODE-RESCUE
Packet ID: \(sentPacket.messageId)
Configured Initial TTL: 2
---------------------------------------------------------------

PACKET FORWARDING:
""")
        }
        
        // Wait briefly for in-memory synchronous routing to complete
        Thread.sleep(forTimeInterval: 0.15)
        
        transferLock.lock()
        let transfers = capturedTransfers
        transferLock.unlock()
        
        let sosTransfers = transfers.filter { $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId }
        let ackTransfers = transfers.filter { $0.packet.messageType == .ack && $0.packet.payload == "ACK:\(sentPacket.messageId)" }
        
        // Hop 1: A -> B (packet has TTL 2, hop 0)
        // Hop 2: B -> C (packet decremented to TTL 1, hop 1)
        // Node C drops packet because TTL <= 1, preventing transmission to Rescue!
        let reachedB = sosTransfers.contains { $0.sender == "NODE-A" && $0.recipient == "NODE-B" }
        let reachedC = sosTransfers.contains { $0.sender == "NODE-B" && $0.recipient == "NODE-C" }
        let reachedRescue = sosTransfers.contains { $0.recipient == "NODE-RESCUE" }
        
        let isDroppedAtC = reachedB && reachedC && !reachedRescue
        let ackGenerated = !ackTransfers.isEmpty
        let isRescueDelivered = packetDeliveredAtRescue
        
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        let isDeliveredAtA = (recordA?.status == .delivered)
        
        let isSuccess = isDroppedAtC && !isRescueDelivered && !ackGenerated && !isDeliveredAtA
        
        if !silent {
            if reachedB {
                print("[FORWARD] NODE-A → NODE-B")
                print("TTL: 2 → 1")
                print("Hop Count: 0 → 1\n")
            }
            
            if reachedC {
                print("[FORWARD] NODE-B → NODE-C")
                print("TTL: 1 → 0 (EXPIRED)")
                print("Hop Count: 1 → 2\n")
            }
            
            print("[DROP] NODE-C")
            print("Packet \(sentPacket.messageId) dropped due to TTL exhaustion (TTL <= 1) before reaching NODE-RESCUE\n")
            
            print("""
===============================================================
EVALUATION SUMMARY
===============================================================
EXPECTED DROP: \(isDroppedAtC ? "PASS" : "FAIL")
RESCUE DELIVERY: \(isRescueDelivered ? "DELIVERED (FAIL)" : "NOT DELIVERED")
ACK: \(ackGenerated ? "GENERATED (FAIL)" : "NOT GENERATED")
RESULT: \(isSuccess ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        return SimulationResult(
            packetId: sentPacket.messageId,
            initialTtl: 2,
            dropNodeId: "NODE-C",
            isDroppedAsExpected: isDroppedAtC,
            rescueReceived: isRescueDelivered,
            ackGenerated: ackGenerated,
            isSuccess: isSuccess
        )
    }
}

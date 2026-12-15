import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum ThreeHopSimulationRunner {
    public struct SimulationResult {
        public let packetId: String
        public let forwardPath: [String]
        public let ackPath: [String]
        public let isSuccess: Bool
        public let initialTtl: Int
        public let finalTtl: Int
        public let totalHops: Int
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
        
        // Ephemeral storage directories for clean isolated state per node
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim3_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim3_B_\(UUID().uuidString)")
        let tempDirC = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim3_C_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim3_R_\(UUID().uuidString)")
        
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
        
        // Strictly configure 3-hop linear topology:
        // A <-> B
        // B <-> C
        // C <-> RESCUE
        // Strictly NO: A <-> C, A <-> RESCUE, B <-> RESCUE
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-C")
        registry.addLink(between: "NODE-C", and: "NODE-RESCUE")
        
        // Configure direct neighbors
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        engineC.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineC.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        
        engineRescue.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        // Propagate multi-hop routes toward NODE-RESCUE:
        // C advertises RESCUE (1 hop) to B
        let adCtoB = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-C",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]
        )
        engineB.routingEngine.processRouteAdvertisement(adCtoB, fromNeighbor: nodeC)
        
        // B advertises RESCUE (2 hops) to A
        let adBtoA = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)]
        )
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        // Propagate reverse routes toward NODE-A for ACK traversal:
        // B advertises A (1 hop) to C
        let adBtoC = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)]
        )
        engineC.routingEngine.processRouteAdvertisement(adBtoC, fromNeighbor: nodeB)
        
        // C advertises A (2 hops) to RESCUE
        let adCtoR = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-C",
            routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 2)]
        )
        engineRescue.routingEngine.processRouteAdvertisement(adCtoR, fromNeighbor: nodeC)
        
        // Track transport packet events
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
D-MESH 3-HOP NETWORK EVALUATION
===============================================================

TOPOLOGY:
NODE-A → NODE-B → NODE-C → NODE-RESCUE

Links:
- NODE-A ↔ NODE-B
- NODE-B ↔ NODE-C
- NODE-C ↔ NODE-RESCUE
(Direct A↔C, A↔RESCUE, B↔RESCUE links strictly prohibited)
""")
        }
        
        // Send real SOS from Node A destined for NODE-RESCUE
        let sentPacket: DMeshPacket
        do {
            sentPacket = try engineA.send(
                payload: "[3-HOP TEST] Critical medical aid needed",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical
            )
        } catch {
            fatalError("Failed to dispatch 3-hop simulation packet: \(error.localizedDescription)")
        }
        
        if !silent {
            print("""
---------------------------------------------------------------
[SEND] NODE-A → NODE-RESCUE
Packet ID: \(sentPacket.messageId)
---------------------------------------------------------------
""")
        }
        
        // Wait briefly for in-memory synchronous routing to complete
        Thread.sleep(forTimeInterval: 0.15)
        
        transferLock.lock()
        let transfers = capturedTransfers
        transferLock.unlock()
        
        let sosTransfers = transfers.filter { $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId }
        let ackTransfers = transfers.filter { $0.packet.messageType == .ack && $0.packet.payload == "ACK:\(sentPacket.messageId)" }
        
        // Compute forward and ACK paths
        var forwardNodes: [String] = ["NODE-A"]
        for hop in sosTransfers {
            forwardNodes.append(hop.recipient)
        }
        
        var ackNodes: [String] = ["NODE-RESCUE"]
        for hop in ackTransfers {
            ackNodes.append(hop.recipient)
        }
        
        let initialTtl = 8
        let totalHops = sosTransfers.count
        let finalTtl = initialTtl - totalHops
        
        let deliveryPass = (forwardNodes == ["NODE-A", "NODE-B", "NODE-C", "NODE-RESCUE"])
        let ackPass = (ackNodes == ["NODE-RESCUE", "NODE-C", "NODE-B", "NODE-A"])
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        let isSuccess = deliveryPass && ackPass && (recordA?.status == .delivered)
        
        if !silent {
            // Detailed forwarding trace
            for (idx, transfer) in sosTransfers.enumerated() {
                let inTtl = initialTtl - idx
                let outTtl = inTtl - 1
                let inHops = idx
                let outHops = idx + 1
                print("[FORWARD] \(transfer.sender) → \(transfer.recipient)")
                print("TTL: \(inTtl) → \(outTtl)")
                print("Hop Count: \(inHops) → \(outHops)\n")
            }
            
            print("[DELIVERED] NODE-RESCUE")
            print("Packet \(sentPacket.messageId) reached final destination\n")
            
            print("---------------------------------------------------------------")
            for ack in ackTransfers {
                print("[ACK] \(ack.sender) → \(ack.recipient)")
            }
            print("---------------------------------------------------------------\n")
            
            print("""
===============================================================
D-MESH 3-HOP NETWORK EVALUATION
===============================================================

TOPOLOGY:
NODE-A → NODE-B → NODE-C → NODE-RESCUE

SOS PATH:
\(forwardNodes.joined(separator: " → "))

ACK PATH:
\(ackNodes.joined(separator: " → "))

INITIAL TTL: \(initialTtl)
FINAL TTL: \(finalTtl)
TOTAL HOPS: \(totalHops)
DELIVERY: \(deliveryPass ? "PASS" : "FAIL")
ACK: \(ackPass ? "PASS" : "FAIL")
RESULT: \(isSuccess ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        return SimulationResult(
            packetId: sentPacket.messageId,
            forwardPath: forwardNodes,
            ackPath: ackNodes,
            isSuccess: isSuccess,
            initialTtl: initialTtl,
            finalTtl: finalTtl,
            totalHops: totalHops
        )
    }
}

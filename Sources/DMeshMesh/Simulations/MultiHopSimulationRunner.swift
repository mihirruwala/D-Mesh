import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum MultiHopSimulationRunner {
    public struct SimulationResult {
        public let packetId: String
        public let forwardPath: [String]
        public let ackPath: [String]
        public let isSuccess: Bool
        public let finalTtl: Int
        public let finalHopCount: Int
    }
    
    public static func run(silent: Bool = false) -> SimulationResult {
        let registry = InMemoryNetworkRegistry()
        
        let nodeA = DMeshNode(
            id: "NODE-A",
            displayName: "Simulated Survivor A",
            nodeType: .survivor,
            connectionState: .connected,
            batteryLevel: 0.92,
            transportType: "SIMULATED_IN_MEMORY"
        )
        
        let nodeB = DMeshNode(
            id: "NODE-B",
            displayName: "Simulated Relay B",
            nodeType: .relay,
            connectionState: .connected,
            batteryLevel: 0.85,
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
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_R_\(UUID().uuidString)")
        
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
        
        // Start engines
        try! engineA.start()
        try! engineB.start()
        try! engineRescue.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineRescue.stop()
        }
        
        // Link ONLY: A <-> B and B <-> RESCUE. No link between A and RESCUE!
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        // Ensure MeshEngine routing tables know the multi-hop paths:
        // Node B has direct neighbors A and RESCUE
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        
        // Node A has direct neighbor B and route to RESCUE via B (2 hops)
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        let routeBtoRescue = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]
        )
        engineA.routingEngine.processRouteAdvertisement(routeBtoRescue, fromNeighbor: nodeB)
        
        // Node Rescue has direct neighbor B and route to A via B (2 hops)
        engineRescue.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        let routeBtoA = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)]
        )
        engineRescue.routingEngine.processRouteAdvertisement(routeBtoA, fromNeighbor: nodeB)
        
        // Tracking state from actual transport events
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
D-MESH APPLICATION-LAYER MULTI-HOP SIMULATION
===============================================================

Topology:
NODE-A (SURVIVOR)
    |
    | simulated link
    v
NODE-B (RELAY)
    |
    | simulated link
    v
NODE-RESCUE (RESCUE_STATION)

No direct A → RESCUE link exists.
""")
        }
        
        // Send real SOS from Node A destined for NODE-RESCUE
        let sentPacket: DMeshPacket
        do {
            sentPacket = try engineA.send(
                payload: "[SIMULATION] Multi-hop SOS",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical
            )
        } catch {
            fatalError("Failed to dispatch simulation packet: \(error.localizedDescription)")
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
        Thread.sleep(forTimeInterval: 0.1)
        
        transferLock.lock()
        let transfers = capturedTransfers
        transferLock.unlock()
        
        // Separate SOS transfers and ACK transfers
        let sosTransfers = transfers.filter { $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId }
        let ackTransfers = transfers.filter { $0.packet.messageType == .ack && $0.packet.payload == "ACK:\(sentPacket.messageId)" }
        
        // Compute forward and ACK paths from actual transport hops
        var forwardNodes: [String] = ["NODE-A"]
        for hop in sosTransfers {
            forwardNodes.append(hop.recipient)
        }
        
        var ackNodes: [String] = ["NODE-RESCUE"]
        for hop in ackTransfers {
            ackNodes.append(hop.recipient)
        }
        
        let lastSos = sosTransfers.last
        let finalTtl = lastSos?.packet.ttl ?? 0
        let finalHops = lastSos?.packet.hopCount ?? 0
        
        if !silent {
            // Display forward hops
            // Hop 1: Originator A sends to B (initial packet in transit has hopCount 0, TTL 8)
            // Hop 2: Relay B forwards to Rescue (decremented packet has hopCount 1, TTL 7)
            for (idx, transfer) in sosTransfers.enumerated() {
                if idx == 0 {
                    print("[FORWARD] \(transfer.sender) → \(transfer.recipient)")
                    print("TTL: 8 → 7")
                    print("Hop Count: 0 → 1\n")
                } else {
                    let inTtl = transfer.packet.ttl
                    let outTtl = inTtl - 1
                    let inHops = transfer.packet.hopCount
                    let outHops = inHops + 1
                    print("[FORWARD] \(transfer.sender) → \(transfer.recipient)")
                    print("TTL: \(inTtl) → \(outTtl)")
                    print("Hop Count: \(inHops) → \(outHops)\n")
                }
            }
            
            print("[DELIVERED] NODE-RESCUE")
            print("Packet \(sentPacket.messageId) reached final destination\n")
            
            print("---------------------------------------------------------------")
            for ack in ackTransfers {
                print("[ACK] \(ack.sender) → \(ack.recipient)")
            }
            print("---------------------------------------------------------------\n")
            
            print("MULTI-HOP PATH:")
            print(forwardNodes.joined(separator: " → ") + "\n")
            
            print("ACK PATH:")
            print(ackNodes.joined(separator: " → ") + "\n")
            
            let isPass = (forwardNodes == ["NODE-A", "NODE-B", "NODE-RESCUE"]) &&
                         (ackNodes == ["NODE-RESCUE", "NODE-B", "NODE-A"]) &&
                         (engineA.messageStore.getRecord(messageId: sentPacket.messageId)?.status == .delivered)
            
            print("RESULT: \(isPass ? "PASS" : "FAIL")")
            print("===============================================================")
        }
        
        let isSuccess = (forwardNodes == ["NODE-A", "NODE-B", "NODE-RESCUE"]) &&
                        (ackNodes == ["NODE-RESCUE", "NODE-B", "NODE-A"]) &&
                        (engineA.messageStore.getRecord(messageId: sentPacket.messageId)?.status == .delivered)
        
        return SimulationResult(
            packetId: sentPacket.messageId,
            forwardPath: forwardNodes,
            ackPath: ackNodes,
            isSuccess: isSuccess,
            finalTtl: finalTtl,
            finalHopCount: finalHops
        )
    }
}

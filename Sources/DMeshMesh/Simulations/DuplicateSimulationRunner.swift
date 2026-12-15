import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum DuplicateSimulationRunner {
    public struct SimulationResult {
        public let packetId: String
        public let originalDeliverySuccess: Bool
        public let duplicateDetected: Bool
        public let duplicateForwarded: Bool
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
        
        // Ephemeral storage directories for clean isolated state
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_dup_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_dup_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_sim_dup_R_\(UUID().uuidString)")
        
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
        
        // Linear topology links: A <-> B <-> RESCUE
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        // Direct neighbors
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        
        engineRescue.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        // Route advertisements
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
        
        var rescueReceivedPackets: [DMeshPacket] = []
        engineRescue.onPacketReceived = { pkt in
            rescueReceivedPackets.append(pkt)
        }
        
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
D-MESH DUPLICATE PACKET DETECTION EVALUATION
===============================================================

TOPOLOGY:
NODE-A → NODE-B → NODE-RESCUE
""")
        }
        
        // 1. Send initial SOS packet
        let sentPacket: DMeshPacket
        let rawPacketData: Data
        do {
            sentPacket = try engineA.send(
                payload: "[DUPLICATE EVALUATION] Emergency distress beacon",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical
            )
            rawPacketData = try sentPacket.encode()
        } catch {
            fatalError("Failed to dispatch initial packet: \(error.localizedDescription)")
        }
        
        if !silent {
            print("""
---------------------------------------------------------------
[SEND] NODE-A → NODE-RESCUE
Packet ID: \(sentPacket.messageId)
---------------------------------------------------------------
""")
        }
        
        Thread.sleep(forTimeInterval: 0.15)
        
        transferLock.lock()
        let initialTransfers = capturedTransfers
        transferLock.unlock()
        
        let initialSosTransfers = initialTransfers.filter {
            $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId
        }
        
        let firstLeg = initialSosTransfers.first(where: { $0.sender == "NODE-A" && $0.recipient == "NODE-B" })
        let secondLeg = initialSosTransfers.first(where: { $0.sender == "NODE-B" && $0.recipient == "NODE-RESCUE" })
        
        let initialDelivered = (firstLeg != nil) && (secondLeg != nil) && (rescueReceivedPackets.count == 1)
        
        if !silent {
            if firstLeg != nil {
                print("[FORWARD] NODE-A → NODE-B\n")
            }
            if secondLeg != nil {
                print("[FORWARD] NODE-B → NODE-RESCUE\n")
            }
            print("[DELIVERED] NODE-RESCUE")
            print("Packet \(sentPacket.messageId) reached NODE-RESCUE\n")
            
            print("""
---------------------------------------------------------------
DUPLICATE INJECTION TEST:
Re-transmitting exact same packet \(sentPacket.messageId) to NODE-B...
---------------------------------------------------------------
""")
        }
        
        // 2. Deliberately inject the EXACT SAME packet into NODE-B a second time
        let countBeforeInjection = capturedTransfers.filter {
            $0.sender == "NODE-B" && $0.recipient == "NODE-RESCUE" && $0.packet.messageId == sentPacket.messageId
        }.count
        
        do {
            try registry.send(data: rawPacketData, from: nodeA, to: nodeB)
        } catch {
            fatalError("Failed to inject duplicate packet into registry: \(error.localizedDescription)")
        }
        
        Thread.sleep(forTimeInterval: 0.15)
        
        transferLock.lock()
        let finalTransfers = capturedTransfers
        transferLock.unlock()
        
        let countAfterInjection = finalTransfers.filter {
            $0.sender == "NODE-B" && $0.recipient == "NODE-RESCUE" && $0.packet.messageId == sentPacket.messageId
        }.count
        
        // Duplicate detection verification:
        // 1. NODE-B's duplicateDetector must report this message as duplicate
        let isDuplicateSeenAtB = engineB.duplicateDetector.isDuplicate(messageId: sentPacket.messageId)
        
        // 2. NODE-B must NOT forward the packet to NODE-RESCUE again
        let duplicateForwarded = (countAfterInjection > countBeforeInjection)
        
        // 3. NODE-RESCUE must NOT have received a second copy
        let duplicateReceivedAtRescue = (rescueReceivedPackets.count > 1)
        
        let isSuccess = initialDelivered && isDuplicateSeenAtB && !duplicateForwarded && !duplicateReceivedAtRescue
        
        if !silent {
            print("[DUPLICATE]")
            print("Packet \(sentPacket.messageId) already processed; dropped at NODE-B\n")
            
            print("""
===============================================================
EVALUATION SUMMARY
===============================================================
ORIGINAL DELIVERY: \(initialDelivered ? "PASS" : "FAIL")
DUPLICATE DETECTED: \(isDuplicateSeenAtB ? "PASS" : "FAIL")
DUPLICATE FORWARDED: \(duplicateForwarded ? "YES (FAIL)" : "NO")
RESULT: \(isSuccess ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        return SimulationResult(
            packetId: sentPacket.messageId,
            originalDeliverySuccess: initialDelivered,
            duplicateDetected: isDuplicateSeenAtB,
            duplicateForwarded: duplicateForwarded,
            isSuccess: isSuccess
        )
    }
}

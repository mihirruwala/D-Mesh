import XCTest
@testable import DMeshCore
@testable import DMeshTransport
@testable import DMeshMesh
@testable import DMeshPersistence
@testable import DMeshSecurity
@testable import DMeshUI

final class DMeshAutomatedTests: XCTestCase {
    
    // MARK: - 1. Packet Serialization Tests
    func testPacketSerializationAndDeserialization() throws {
        let location = DMeshLocation(latitude: 37.7749, longitude: -122.4194, accuracy: 5.0)
        let packet = DMeshPacket(
            messageId: "TEST-100",
            sourceNode: "NODE-A",
            destinationNode: "NODE-B",
            messageType: .sos,
            priority: .critical,
            timestamp: Date(),
            ttl: 8,
            hopCount: 0,
            payload: "Collapsed wall at stairwell",
            location: location
        )
        
        let encodedData = try packet.encode()
        XCTAssertFalse(encodedData.isEmpty)
        
        let decodedPacket = try DMeshPacket.decode(from: encodedData)
        XCTAssertEqual(decodedPacket.messageId, "TEST-100")
        XCTAssertEqual(decodedPacket.sourceNode, "NODE-A")
        XCTAssertEqual(decodedPacket.destinationNode, "NODE-B")
        XCTAssertEqual(decodedPacket.messageType, .sos)
        XCTAssertEqual(decodedPacket.priority, .critical)
        XCTAssertEqual(decodedPacket.ttl, 8)
        XCTAssertEqual(decodedPacket.hopCount, 0)
        XCTAssertEqual(decodedPacket.payload, "Collapsed wall at stairwell")
        XCTAssertNotNil(decodedPacket.location)
        XCTAssertEqual(decodedPacket.location?.latitude, 37.7749)
        XCTAssertEqual(decodedPacket.location?.longitude, -122.4194)
    }
    
    // MARK: - 2. TTL and Expiration Tests
    func testTTLExpirationAndDecrementation() {
        let packet = DMeshPacket(
            messageId: "TTL-001",
            sourceNode: "NODE-A",
            destinationNode: "NODE-Z",
            ttl: 2,
            hopCount: 0,
            payload: "Testing TTL"
        )
        
        XCTAssertFalse(packet.isExpired())
        
        // Hop 1
        guard let hop1 = packet.decrementedTTL() else {
            XCTFail("Should allow decrement from TTL 2")
            return
        }
        XCTAssertEqual(hop1.ttl, 1)
        XCTAssertEqual(hop1.hopCount, 1)
        
        // Hop 2: TTL would reach 0 -> decrementedTTL returns nil to halt infinite forwarding
        let hop2 = hop1.decrementedTTL()
        XCTAssertNil(hop2, "Packet must not be forwardable when TTL reaches 1")
    }
    
    func testTTLExhaustionDropInForwardingEngine() {
        let nodeLocal = DMeshNode(id: "NODE-LOCAL", displayName: "Local")
        let dup = DuplicateDetector()
        let topo = TopologyManager()
        let routing = RoutingEngine(topologyManager: topo)
        let engine = ForwardingEngine(localNode: nodeLocal, duplicateDetector: dup, routingEngine: routing)
        
        // Packet with TTL = 1 arriving at intermediate node destined for somewhere else
        let packet = DMeshPacket(
            messageId: "EXPIRE-01",
            sourceNode: "NODE-ORIGIN",
            destinationNode: "NODE-FAR",
            ttl: 1,
            hopCount: 3,
            payload: "Expiring packet"
        )
        
        let result = engine.processIncoming(packet: packet)
        if case .expired(let id) = result {
            XCTAssertEqual(id, "EXPIRE-01")
        } else {
            XCTFail("Forwarding engine must drop expired packet")
        }
    }
    
    // MARK: - 3. Duplicate Detection Tests
    func testDuplicateDetection() {
        let detector = DuplicateDetector(cacheLimit: 10, ttlSeconds: 10)
        
        let msgId = "DUP-999"
        XCTAssertFalse(detector.isDuplicate(messageId: msgId), "First occurrence is not duplicate")
        detector.markSeen(messageId: msgId)
        XCTAssertTrue(detector.isDuplicate(messageId: msgId), "Second occurrence must be detected as duplicate")
        XCTAssertTrue(detector.isDuplicate(messageId: msgId), "Third occurrence must be detected as duplicate")
        
        let differentMsgId = "DUP-888"
        XCTAssertFalse(detector.isDuplicate(messageId: differentMsgId), "New message ID must not be marked duplicate")
    }
    
    // MARK: - 4. Routing Engine (BFS / Shortest Path) Tests
    func testMultiHopRoutingPathSelection() {
        let topo = TopologyManager()
        let routing = RoutingEngine(topologyManager: topo)
        
        let nodeLocal = DMeshNode(id: "LOCAL", displayName: "Local")
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B")
        let nodeC = DMeshNode(id: "NODE-C", displayName: "Relay C")
        let nodeRescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        topo.registerLocalNode(nodeLocal)
        
        // Topology: LOCAL <-> NODE-B <-> NODE-C <-> NODE-RESCUE
        routing.updateDirectNeighbor(nodeB, isConnected: true)
        routing.updateTopology(source: nodeB, neighbors: [nodeLocal, nodeC])
        routing.updateTopology(source: nodeC, neighbors: [nodeB, nodeRescue])
        routing.updateTopology(source: nodeRescue, neighbors: [nodeC])
        
        // Next hop from LOCAL to NODE-RESCUE must be NODE-B
        let nextHop = routing.nextHop(forDestination: "NODE-RESCUE")
        XCTAssertNotNil(nextHop)
        XCTAssertEqual(nextHop?.id, "NODE-B", "Routing engine must select NODE-B as next hop towards NODE-RESCUE")
    }
    
    // MARK: - 5. Route Advertisement Creation & Dynamic Discovery
    func testRouteAdvertisementCreationAndParsing() throws {
        let items = [
            DMeshRouteItem(destinationId: "NODE-B", hopCount: 1),
            DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)
        ]
        let packet = try DMeshPacket.createRouteUpdate(sourceNode: "NODE-A", routes: items)
        XCTAssertEqual(packet.messageType, .routeUpdate)
        XCTAssertEqual(packet.destinationNode, "*")
        XCTAssertEqual(packet.ttl, 1)
        
        let decodedAd = packet.decodeRouteAdvertisement()
        XCTAssertNotNil(decodedAd)
        XCTAssertEqual(decodedAd?.advertisingNodeId, "NODE-A")
        XCTAssertEqual(decodedAd?.routes.count, 2)
        XCTAssertEqual(decodedAd?.routes[1].destinationId, "NODE-RESCUE")
        XCTAssertEqual(decodedAd?.routes[1].hopCount, 2)
    }
    
    func testDynamicRouteUpdateProcessingInRoutingEngine() {
        let topo = TopologyManager()
        let routing = RoutingEngine(topologyManager: topo)
        
        let nodeRelay = DMeshNode(id: "NODE-RELAY", displayName: "Relay B")
        routing.updateDirectNeighbor(nodeRelay, isConnected: true)
        
        // Relay advertises route to RESCUE with metric 1 hop away from Relay
        let advertisement = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-RELAY",
            routes: [
                DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)
            ]
        )
        
        routing.processRouteAdvertisement(advertisement, fromNeighbor: nodeRelay)
        
        // Local node's next hop for NODE-RESCUE should now be NODE-RELAY with hop count 2
        let table = routing.getRoutingTable()
        XCTAssertNotNil(table["NODE-RESCUE"])
        XCTAssertEqual(table["NODE-RESCUE"]?.nextHop.id, "NODE-RELAY")
        XCTAssertEqual(table["NODE-RESCUE"]?.hopCount, 2)
        XCTAssertEqual(table["NODE-RESCUE"]?.state, .active)
        
        let nextHop = routing.nextHop(forDestination: "NODE-RESCUE")
        XCTAssertEqual(nextHop?.id, "NODE-RELAY")
    }
    
    // MARK: - 6. Route Invalidation on Peer Disconnect
    func testRouteInvalidationOnPeerDisconnect() {
        let topo = TopologyManager()
        let routing = RoutingEngine(topologyManager: topo)
        
        let nodeRelay = DMeshNode(id: "NODE-RELAY", displayName: "Relay")
        routing.updateDirectNeighbor(nodeRelay, isConnected: true)
        
        let advertisement = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-RELAY",
            routes: [
                DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)
            ]
        )
        routing.processRouteAdvertisement(advertisement, fromNeighbor: nodeRelay)
        XCTAssertNotNil(routing.getRoutingTable()["NODE-RESCUE"])
        
        // Disconnect Relay
        routing.updateDirectNeighbor(nodeRelay, isConnected: false)
        
        // Routes through NODE-RELAY must be invalidated
        XCTAssertNil(routing.getRoutingTable()["NODE-RESCUE"])
        XCTAssertNil(routing.getRoutingTable()["NODE-RELAY"])
    }
    
    // MARK: - 7. Multi-Hop Forwarding & Destination Delivery
    func testForwardingEngineMultiHopAndLocalDelivery() {
        let nodeRelay = DMeshNode(id: "NODE-RELAY", displayName: "Relay")
        let nodeNext = DMeshNode(id: "NODE-NEXT", displayName: "Next Hop")
        
        let dup = DuplicateDetector()
        let topo = TopologyManager()
        topo.registerLocalNode(nodeRelay)
        
        let routing = RoutingEngine(topologyManager: topo)
        routing.updateDirectNeighbor(nodeNext, isConnected: true)
        
        let engine = ForwardingEngine(localNode: nodeRelay, duplicateDetector: dup, routingEngine: routing)
        
        // Case A: Packet destined for NODE-RELAY -> must be delivered locally
        let packetForUs = DMeshPacket(
            messageId: "FOR-US",
            sourceNode: "NODE-SOURCE",
            destinationNode: "NODE-RELAY",
            payload: "Hello Relay"
        )
        let resultUs = engine.processIncoming(packet: packetForUs)
        if case .deliveredLocally(let p) = resultUs {
            XCTAssertEqual(p.messageId, "FOR-US")
        } else {
            XCTFail("Packet destined for local node should be deliveredLocally")
        }
        
        // Case B: Duplicate packet -> must be dropped
        let resultDup = engine.processIncoming(packet: packetForUs)
        if case .duplicate = resultDup {
            // Success
        } else {
            XCTFail("Duplicate packet was not identified")
        }
        
        // Case C: Multi-hop forwarding to NODE-NEXT
        let packetForward = DMeshPacket(
            messageId: "TRANSIT-01",
            sourceNode: "NODE-SOURCE",
            destinationNode: "NODE-NEXT",
            ttl: 8,
            hopCount: 1,
            payload: "Forward me"
        )
        let resultForward = engine.processIncoming(packet: packetForward)
        if case .forwarded(let forwarded, let nextHop) = resultForward {
            XCTAssertEqual(forwarded.ttl, 7)
            XCTAssertEqual(forwarded.hopCount, 2)
            XCTAssertEqual(nextHop.id, "NODE-NEXT")
        } else {
            XCTFail("Forwarding engine failed to forward transit packet")
        }
    }
    
    // MARK: - 8. Store-and-Forward Queueing
    func testStoreAndForwardQueueingWhenNoRoute() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let messageStore = MessageStore(storageDirectory: tempDir)
        let saf = StoreAndForwardManager(messageStore: messageStore)
        
        let packet = DMeshPacket(
            messageId: "QUEUED-001",
            sourceNode: "NODE-A",
            destinationNode: "UNREACHABLE-NODE",
            priority: .critical,
            payload: "Emergency trapped"
        )
        
        saf.queueMessage(packet)
        
        let pending = messageStore.pendingMessages()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.packet.messageId, "QUEUED-001")
        XCTAssertEqual(pending.first?.status, .queued)
    }
    
    // MARK: - 9. Store-and-Forward Drain and Re-Routing on Route Discovery
    func testStoreAndForwardDrainUponRouteRestoration() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let messageStore = MessageStore(storageDirectory: tempDir)
        let saf = StoreAndForwardManager(messageStore: messageStore)
        let topo = TopologyManager()
        let routing = RoutingEngine(topologyManager: topo)
        
        let packet = DMeshPacket(
            messageId: "RETRY-01",
            sourceNode: "NODE-LOCAL",
            destinationNode: "NODE-RESCUE",
            priority: .critical,
            ttl: 8,
            hopCount: 0,
            payload: "Urgent SOS"
        )
        saf.queueMessage(packet)
        
        var drainedPackets: [DMeshPacket] = []
        saf.drainQueue(routingEngine: routing) { pkt, _ in
            drainedPackets.append(pkt)
        }
        XCTAssertTrue(drainedPackets.isEmpty, "Should not drain when route is missing")
        
        // Now connect route to NODE-RESCUE via NODE-RELAY
        let relay = DMeshNode(id: "NODE-RELAY", displayName: "Relay")
        routing.updateDirectNeighbor(relay, isConnected: true)
        routing.processRouteAdvertisement(
            DMeshRouteAdvertisement(advertisingNodeId: "NODE-RELAY", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]),
            fromNeighbor: relay
        )
        
        saf.drainQueue(routingEngine: routing) { pkt, nextHop in
            drainedPackets.append(pkt)
            XCTAssertEqual(nextHop.id, "NODE-RELAY")
        }
        XCTAssertEqual(drainedPackets.count, 1)
        XCTAssertEqual(drainedPackets.first?.messageId, "RETRY-01")
        XCTAssertEqual(messageStore.getRecord(messageId: "RETRY-01")?.status, .forwarded)
    }
    
    // MARK: - 10. Priority Queue Ordering (Critical over Routine)
    func testPriorityQueueOrderingInStoreAndForward() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let store = MessageStore(storageDirectory: tempDir)
        
        let routinePacket = DMeshPacket(
            messageId: "ROUTINE-01",
            sourceNode: "A",
            destinationNode: "B",
            priority: .routine,
            payload: "Status update"
        )
        let criticalPacket = DMeshPacket(
            messageId: "CRITICAL-01",
            sourceNode: "A",
            destinationNode: "B",
            priority: .critical,
            payload: "Severe emergency"
        )
        
        store.save(packet: routinePacket, status: .queued)
        store.save(packet: criticalPacket, status: .queued)
        
        let pending = store.pendingMessages()
        XCTAssertEqual(pending.count, 2)
        XCTAssertEqual(pending.first?.packet.messageId, "CRITICAL-01", "Critical emergency message must be at front of queue")
        XCTAssertEqual(pending.last?.packet.messageId, "ROUTINE-01")
    }
    
    // MARK: - 11. Multi-Hop End-to-End Delivery Across 2 Physical/Simulated Hops (A -> B -> C)
    func testTwoHopMessageDelivery() throws {
        let tempA = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempB = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempC = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: tempA)
            try? FileManager.default.removeItem(at: tempB)
            try? FileManager.default.removeItem(at: tempC)
        }
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A")
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B")
        let nodeC = DMeshNode(id: "NODE-C", displayName: "Rescue C", nodeType: .rescueStation)
        
        let transportA = MockTransport(localNode: nodeA)
        let transportB = MockTransport(localNode: nodeB)
        let transportC = MockTransport(localNode: nodeC)
        
        let engineA = MeshEngine(localNode: nodeA, transport: transportA, storageDirectory: tempA)
        let engineB = MeshEngine(localNode: nodeB, transport: transportB, storageDirectory: tempB)
        let engineC = MeshEngine(localNode: nodeC, transport: transportC, storageDirectory: tempC)
        
        try engineA.start()
        try engineB.start()
        try engineC.start()
        
        // Link A <-> B
        transportA.onSend = { data, recipient in
            if recipient.id == "NODE-B" { transportB.simulateReceive(data: data, from: nodeA) }
        }
        transportB.onSend = { data, recipient in
            if recipient.id == "NODE-A" { transportA.simulateReceive(data: data, from: nodeB) }
            if recipient.id == "NODE-C" { transportC.simulateReceive(data: data, from: nodeB) }
        }
        transportC.onSend = { data, recipient in
            if recipient.id == "NODE-B" { transportB.simulateReceive(data: data, from: nodeC) }
        }
        
        transportA.simulatePeerConnection(peer: nodeB)
        transportB.simulatePeerConnection(peer: nodeA)
        transportB.simulatePeerConnection(peer: nodeC)
        transportC.simulatePeerConnection(peer: nodeB)
        
        // Node B advertises route to Node C to Node A
        let adB = DMeshRouteAdvertisement(
            advertisingNodeId: "NODE-B",
            routes: [DMeshRouteItem(destinationId: "NODE-C", hopCount: 1)]
        )
        engineA.routingEngine.processRouteAdvertisement(adB, fromNeighbor: nodeB)
        
        // Verify Node A route table knows Node C via Node B
        XCTAssertEqual(engineA.routingEngine.nextHop(forDestination: "NODE-C")?.id, "NODE-B")
        
        var deliveredToC: DMeshPacket?
        engineC.onPacketReceived = { pkt in
            deliveredToC = pkt
        }
        
        // Node A dispatches message to Node C
        let sentPacket = try engineA.send(payload: "SOS 2-Hop", destination: "NODE-C", messageType: .sos, priority: .critical)
        
        XCTAssertNotNil(deliveredToC)
        XCTAssertEqual(deliveredToC?.messageId, sentPacket.messageId)
        XCTAssertEqual(deliveredToC?.hopCount, 1)
        XCTAssertEqual(deliveredToC?.ttl, 7)
        
        // Verify Node A received ACK from Node C via Node B
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        XCTAssertEqual(recordA?.status, .delivered)
        
        engineA.stop()
        engineB.stop()
        engineC.stop()
    }
    
    // MARK: - 12. Multi-Hop End-to-End Across 3 Hops (Survivor A -> Relay B -> Relay C -> Rescue)
    func testThreeHopMessageAndACKTraversal() throws {
        let tempA = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempB = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempC = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempR = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: tempA)
            try? FileManager.default.removeItem(at: tempB)
            try? FileManager.default.removeItem(at: tempC)
            try? FileManager.default.removeItem(at: tempR)
        }
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A")
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B")
        let nodeC = DMeshNode(id: "NODE-C", displayName: "Relay C")
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        let transportA = MockTransport(localNode: nodeA)
        let transportB = MockTransport(localNode: nodeB)
        let transportC = MockTransport(localNode: nodeC)
        let transportR = MockTransport(localNode: nodeR)
        
        let engineA = MeshEngine(localNode: nodeA, transport: transportA, storageDirectory: tempA)
        let engineB = MeshEngine(localNode: nodeB, transport: transportB, storageDirectory: tempB)
        let engineC = MeshEngine(localNode: nodeC, transport: transportC, storageDirectory: tempC)
        let engineR = MeshEngine(localNode: nodeR, transport: transportR, storageDirectory: tempR)
        
        try engineA.start()
        try engineB.start()
        try engineC.start()
        try engineR.start()
        
        // Connect simulated channels: A <-> B <-> C <-> R
        transportA.onSend = { data, recipient in
            if recipient.id == "NODE-B" { transportB.simulateReceive(data: data, from: nodeA) }
        }
        transportB.onSend = { data, recipient in
            if recipient.id == "NODE-A" { transportA.simulateReceive(data: data, from: nodeB) }
            if recipient.id == "NODE-C" { transportC.simulateReceive(data: data, from: nodeB) }
        }
        transportC.onSend = { data, recipient in
            if recipient.id == "NODE-B" { transportB.simulateReceive(data: data, from: nodeC) }
            if recipient.id == "NODE-RESCUE" { transportR.simulateReceive(data: data, from: nodeC) }
        }
        transportR.onSend = { data, recipient in
            if recipient.id == "NODE-C" { transportC.simulateReceive(data: data, from: nodeR) }
        }
        
        transportA.simulatePeerConnection(peer: nodeB)
        transportB.simulatePeerConnection(peer: nodeA)
        transportB.simulatePeerConnection(peer: nodeC)
        transportC.simulatePeerConnection(peer: nodeB)
        transportC.simulatePeerConnection(peer: nodeR)
        transportR.simulatePeerConnection(peer: nodeC)
        
        // Propagate routes:
        // C learns R (1 hop), B learns R via C (2 hops), A learns R via B (3 hops)
        let adCtoB = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineB.routingEngine.processRouteAdvertisement(adCtoB, fromNeighbor: nodeC)
        
        let adBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)])
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        // Reverse routes for ACK:
        // B learns A (1 hop), C learns A via B (2 hops), R learns A via C (3 hops)
        let adBtoC = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)])
        engineC.routingEngine.processRouteAdvertisement(adBtoC, fromNeighbor: nodeB)
        
        let adCtoR = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 2)])
        engineR.routingEngine.processRouteAdvertisement(adCtoR, fromNeighbor: nodeC)
        
        var packetReceivedAtRescue: DMeshPacket?
        engineR.onPacketReceived = { pkt in
            packetReceivedAtRescue = pkt
        }
        
        // Send from A -> RESCUE
        let sentPacket = try engineA.send(payload: "Trapped on 3rd floor", destination: "NODE-RESCUE", messageType: .sos, priority: .critical)
        
        // Verify Rescue Station received packet with 2 hops and decremented TTL
        XCTAssertNotNil(packetReceivedAtRescue)
        XCTAssertEqual(packetReceivedAtRescue?.messageId, sentPacket.messageId)
        XCTAssertEqual(packetReceivedAtRescue?.hopCount, 2)
        XCTAssertEqual(packetReceivedAtRescue?.ttl, 6)
        
        // Verify Node A's status transitioned to DELIVERED by receiving multi-hop ACK!
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        XCTAssertEqual(recordA?.status, .delivered)
        
        engineA.stop()
        engineB.stop()
        engineC.stop()
        engineR.stop()
    }
    
    // MARK: - 13. Intermediate Node Forwards ACK Without Consuming It
    func testIntermediateNodeForwardsACKWithoutConsuming() throws {
        let tempB = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempB) }
        
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B")
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Node A")
        let nodeC = DMeshNode(id: "NODE-C", displayName: "Node C")
        
        let transportB = MockTransport(localNode: nodeB)
        let engineB = MeshEngine(localNode: nodeB, transport: transportB, storageDirectory: tempB)
        try engineB.start()
        
        transportB.simulatePeerConnection(peer: nodeA)
        transportB.simulatePeerConnection(peer: nodeC)
        
        // Node B has direct route to Node A
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        
        var ackDeliveredLocallyAtB = false
        engineB.onDeliveryStatusChanged = { _, _ in
            ackDeliveredLocallyAtB = true
        }
        
        // ACK from C destined for A (passing through B)
        let ackPacket = DMeshPacket(
            messageId: "ACK-IN-TRANSIT",
            sourceNode: "NODE-C",
            destinationNode: "NODE-A",
            messageType: .ack,
            payload: "ACK:ORIGINAL-123"
        )
        let ackData = try ackPacket.encode()
        transportB.simulateReceive(data: ackData, from: nodeC)
        
        // Node B must NOT consume it locally as its own message
        XCTAssertFalse(ackDeliveredLocallyAtB)
        
        // Node B MUST forward it to Node A
        let forwarded = transportB.sentPackets.last
        XCTAssertEqual(forwarded?.recipient.id, "NODE-A")
        
        engineB.stop()
    }
    
    // MARK: - 14. Message Lifecycle: Active Message Cleared After Delivery
    @MainActor
    func testActiveMessageClearedFromEmergencyQueueAfterDelivery() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let viewModel = DMeshViewModel(nodeId: "NODE-SURVIVOR", displayName: "Survivor", storageDirectory: tempDir)
        
        // Initially empty
        XCTAssertTrue(viewModel.emergencyQueue.isEmpty)
        XCTAssertNil(viewModel.activeOutgoingSOS)
        
        // Dispatch SOS
        viewModel.sendSOS(category: "MEDICAL", details: "Heart attack symptoms")
        
        // Now emergencyQueue must contain the active in-flight SOS
        XCTAssertEqual(viewModel.emergencyQueue.count, 1)
        XCTAssertNotNil(viewModel.activeOutgoingSOS)
        let activeId = viewModel.activeOutgoingSOS!.id
        
        // Simulate real ACK arrival from NODE-RESCUE
        let ackPacket = DMeshPacket(
            messageId: "ACK-RESP",
            sourceNode: "NODE-RESCUE",
            destinationNode: "NODE-SURVIVOR",
            messageType: .ack,
            payload: "ACK:\(activeId)"
        )
        if let ackData = try? ackPacket.encode() {
            let rescueNode = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
            viewModel.meshEngine.transport(viewModel.meshEngine.transport, didReceiveData: ackData, fromNode: rescueNode)
        }
        
        viewModel.refreshData()
        
        // After delivery confirmation:
        // 1. emergencyQueue MUST be cleared of delivered message
        XCTAssertTrue(viewModel.emergencyQueue.isEmpty, "Delivered message must not remain in active emergencyQueue")
        
        // 2. activeOutgoingSOS MUST be nil
        XCTAssertNil(viewModel.activeOutgoingSOS, "activeOutgoingSOS must clear after delivery")
        
        // 3. Message MUST still exist in persistent history
        XCTAssertTrue(viewModel.messages.contains(where: { $0.id == activeId }))
        XCTAssertEqual(viewModel.messages.first(where: { $0.id == activeId })?.status, .delivered)
    }
    
    // MARK: - 15. Message Lifecycle: Consecutive Independent SOS Messages
    @MainActor
    func testConsecutiveIndependentSOSPackets() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let viewModel = DMeshViewModel(nodeId: "NODE-SURVIVOR", displayName: "Survivor", storageDirectory: tempDir)
        
        // 1. First SOS
        viewModel.sendSOS(category: "FIRE", details: "Kitchen fire")
        XCTAssertEqual(viewModel.emergencyQueue.count, 1)
        let firstId = viewModel.activeOutgoingSOS!.id
        
        // Deliver first SOS
        let rescueNode = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        let ack1 = DMeshPacket(messageId: "ACK-1", sourceNode: "NODE-RESCUE", destinationNode: "NODE-SURVIVOR", messageType: .ack, payload: "ACK:\(firstId)")
        if let data1 = try? ack1.encode() {
            viewModel.meshEngine.transport(viewModel.meshEngine.transport, didReceiveData: data1, fromNode: rescueNode)
        }
        viewModel.refreshData()
        XCTAssertTrue(viewModel.emergencyQueue.isEmpty)
        
        // 2. Second SOS (e.g. situation worsened)
        viewModel.sendSOS(category: "TRAPPED", details: "Exit blocked by debris")
        XCTAssertEqual(viewModel.emergencyQueue.count, 1)
        let secondId = viewModel.activeOutgoingSOS!.id
        
        // IDs must be unique
        XCTAssertNotEqual(firstId, secondId, "Consecutive SOS broadcasts must have distinct message IDs")
        
        // Messages history must contain BOTH records
        XCTAssertEqual(viewModel.messages.count, 2)
        XCTAssertEqual(viewModel.messages.first(where: { $0.id == firstId })?.status, .delivered)
        XCTAssertNotEqual(viewModel.messages.first(where: { $0.id == secondId })?.status, .delivered)
    }
    
    // MARK: - 16. Security & Cryptographic Integrity Tests
    func testSecurityHMACVerificationAndTamperDetection() {
        let security = DMeshSecurity.shared
        var packet = DMeshPacket(
            messageId: "SEC-101",
            sourceNode: "NODE-A",
            destinationNode: "NODE-RESCUE",
            payload: "Genuine coordinates"
        )
        
        security.sign(packet: &packet)
        XCTAssertNotNil(packet.signature)
        
        // Verification must pass for untampered packet
        let initialVerification = security.verify(packet: packet)
        if case .valid = initialVerification {
            // Expected
        } else {
            XCTFail("Valid packet failed signature verification")
        }
        
        // Tamper test: modify payload without updating signature
        let tamperedPacket = DMeshPacket(
            messageId: packet.messageId,
            sourceNode: packet.sourceNode,
            destinationNode: packet.destinationNode,
            timestamp: packet.timestamp,
            payload: "Tampered payload",
            signature: packet.signature
        )
        
        let tamperedVerification = security.verify(packet: tamperedPacket)
        if case .invalidSignature = tamperedVerification {
            // Expected! Tamper was caught.
        } else {
            XCTFail("Tampered packet signature was not rejected!")
        }
    }
    
    // MARK: - 17. Geographic Projection Tests (WGS84 -> 3D Local Scene)
    func testGeographicProjectionForwardAndInverse() {
        let origin = DMeshLocation(latitude: 12.974937, longitude: 79.165795, altitude: 200.0, accuracy: 5.0)
        let projection = GeographicProjection(origin: origin, metersPerUnit: 1.0)
        
        let origin3D = projection.project(origin)
        XCTAssertEqual(origin3D.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(origin3D.y, 0.0, accuracy: 0.001)
        XCTAssertEqual(origin3D.z, 0.0, accuracy: 0.001)
        
        let target = DMeshLocation(
            latitude: origin.latitude + 0.0004505,
            longitude: origin.longitude + 0.0009228,
            altitude: 210.0,
            accuracy: 8.0
        )
        let target3D = projection.project(target)
        XCTAssertGreaterThan(target3D.x, 90.0) // East (+)
        XCTAssertLessThan(target3D.z, -40.0)  // North (-)
        XCTAssertEqual(target3D.y, 10.0, accuracy: 0.1) // Up (+)
        
        let unprojected = projection.unproject(target3D)
        XCTAssertEqual(unprojected.latitude, target.latitude, accuracy: 0.00001)
        XCTAssertEqual(unprojected.longitude, target.longitude, accuracy: 0.00001)
        XCTAssertEqual(unprojected.altitude ?? 0, target.altitude ?? 0, accuracy: 0.1)
    }
    
    // MARK: - 18. Geographic Distance & Bearing Tests
    func testGeographicDistanceAndBearing() {
        let p1 = DMeshLocation(latitude: 12.974937, longitude: 79.165795, accuracy: 5.0)
        let p2 = DMeshLocation(latitude: 12.975837, longitude: 79.165795, accuracy: 5.0) // directly North
        
        let dist = GeographicProjection.distanceBetween(from: p1, to: p2)
        XCTAssertGreaterThan(dist, 95.0)
        XCTAssertLessThan(dist, 105.0)
        
        let bearing = GeographicProjection.bearing(from: p1, to: p2)
        XCTAssertEqual(bearing, 0.0, accuracy: 1.0)
        
        let centroid = GeographicProjection.computeCentroid(of: [p1, p2])
        XCTAssertNotNil(centroid)
        XCTAssertEqual(centroid!.latitude, (p1.latitude + p2.latitude) / 2.0, accuracy: 0.00001)
    }
    
    // MARK: - 19. Tactical Visualization Models & Real SOS State
    func testTacticalVisualizationStateAndSOS() {
        let survivorLoc = DMeshLocation(latitude: 12.974937, longitude: 79.165795, accuracy: 5.0)
        let sosEvent = TacticalSOSEvent(
            messageId: "SOS-777",
            sourceNode: "NODE-SURVIVOR",
            destinationNode: "NODE-RESCUE",
            category: "MEDICAL",
            details: "Injury reported",
            location: survivorLoc,
            scenePosition: SIMD3<Float>(10, 0, -20),
            status: .created,
            hopCount: 1,
            ttl: 7
        )
        
        XCTAssertFalse(sosEvent.isAcknowledged)
        
        var acknowledgedEvent = sosEvent
        acknowledgedEvent.status = .delivered
        XCTAssertTrue(acknowledgedEvent.isAcknowledged)
        
        let link = TacticalLink(
            sourceNodeId: "NODE-SURVIVOR",
            targetNodeId: "NODE-RESCUE",
            sourcePosition: SIMD3<Float>(10, 0, -20),
            targetPosition: .zero,
            isActive: true,
            isSOSPath: true
        )
        XCTAssertEqual(link.id, "NODE-SURVIVOR->NODE-RESCUE")
        XCTAssertTrue(link.isSOSPath)
    }
    
    // MARK: - 20. Offline Map Tile Math & Procedural Grid Fallback
    func testOfflineMapTileMathAndProceduralGrid() {
        let cache = OfflineMapTileCache.shared
        let loc = DMeshLocation(latitude: 12.974937, longitude: 79.165795, accuracy: 5.0)
        let tile = cache.tileCoordinate(for: loc, zoom: 16)
        
        XCTAssertEqual(tile.zoom, 16)
        XCTAssertGreaterThan(tile.x, 0)
        XCTAssertGreaterThan(tile.y, 0)
        
        let bbox = cache.boundingBox(for: tile)
        XCTAssertLessThan(bbox.minLat, loc.latitude)
        XCTAssertGreaterThan(bbox.maxLat, loc.latitude)
        XCTAssertLessThan(bbox.minLon, loc.longitude)
        XCTAssertGreaterThan(bbox.maxLon, loc.longitude)
        
        let proceduralImage = cache.generateProceduralTacticalGrid(for: tile)
        XCTAssertEqual(proceduralImage.width, 256)
        XCTAssertEqual(proceduralImage.height, 256)
    }
    
    // MARK: - 21. Location Intelligence & Reverse-Geocoding Tests
    func testLocationIntelligenceResolutionAndFormatting() {
        let loc = DMeshLocation(latitude: 12.974937, longitude: 79.165795, accuracy: 4.8)
        let expectation = expectation(description: "Resolve location intelligence")
        
        LocationIntelligenceService.shared.resolve(location: loc) { info in
            XCTAssertEqual(info.latitude, 12.974937, accuracy: 0.0001)
            XCTAssertEqual(info.longitude, 79.165795, accuracy: 0.0001)
            XCTAssertFalse(info.primaryName.isEmpty)
            XCTAssertFalse(info.formattedCoordinates.isEmpty)
            XCTAssertTrue(info.formattedCoordinates.contains("12.974937° N"))
            XCTAssertTrue(info.formattedCoordinates.contains("79.165795° E"))
            XCTAssertEqual(info.formattedAccuracy, "±4.8m GPS Accuracy")
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    // MARK: - 22. Developer Forced Relay Route Selection Test
    func testForcedRelayModeSelectsRelayWhenConnected() {
        let topo = TopologyManager()
        let local = DMeshNode(id: "NODE-A7F2", displayName: "Survivor A")
        let relay = DMeshNode(id: "NODE-B3F1", displayName: "Relay B")
        let rescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station")
        
        topo.registerLocalNode(local)
        let routing = RoutingEngine(topologyManager: topo)
        
        // Direct connections to both relay and rescue
        routing.updateDirectNeighbor(relay, isConnected: true)
        routing.updateDirectNeighbor(rescue, isConnected: true)
        
        // Normally direct route is chosen
        XCTAssertEqual(routing.nextHop(forDestination: "NODE-RESCUE")?.id, "NODE-RESCUE")
        
        // Enable forced relay test mode
        routing.isForcedRelayEnabled = true
        routing.forcedRelayNodeId = "NODE-B3F1"
        
        // Now nextHop MUST select NODE-B3F1 for NODE-RESCUE
        let forcedHop = routing.nextHop(forDestination: "NODE-RESCUE")
        XCTAssertNotNil(forcedHop)
        XCTAssertEqual(forcedHop?.id, "NODE-B3F1")
    }
    
    // MARK: - 23. Developer Forced Relay Aborts When Relay Disconnected Test
    func testForcedRelayModeAbortsWhenRelayNotConnected() {
        let topo = TopologyManager()
        let local = DMeshNode(id: "NODE-A7F2", displayName: "Survivor A")
        let rescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station")
        
        topo.registerLocalNode(local)
        let routing = RoutingEngine(topologyManager: topo)
        
        // Only rescue is connected; NODE-B3F1 is NOT connected
        routing.updateDirectNeighbor(rescue, isConnected: true)
        
        routing.isForcedRelayEnabled = true
        routing.forcedRelayNodeId = "NODE-B3F1"
        
        // Next hop must return nil (relay unavailable) rather than bypassing to direct
        let hop = routing.nextHop(forDestination: "NODE-RESCUE")
        XCTAssertNil(hop, "Forced relay must not silently bypass to direct connection if relay is absent")
    }
    
    // MARK: - 24. Developer Forced Relay Route Topology Reflection Test
    func testForcedRelayModeOverridesKnownRoutes() {
        let topo = TopologyManager()
        let local = DMeshNode(id: "NODE-A7F2", displayName: "Survivor A")
        let relay = DMeshNode(id: "NODE-B3F1", displayName: "Relay B")
        
        topo.registerLocalNode(local)
        let routing = RoutingEngine(topologyManager: topo)
        
        routing.updateDirectNeighbor(relay, isConnected: true)
        routing.isForcedRelayEnabled = true
        routing.forcedRelayNodeId = "NODE-B3F1"
        
        let routes = routing.allKnownRoutes()
        XCTAssertEqual(routes["NODE-RESCUE"], ["NODE-B3F1", "NODE-RESCUE"])
    }
    
    // MARK: - 25. Battery Service State Formatting Test
    func testBatteryServiceStateAndFormatting() {
        let service = BatteryService()
        
        service.updateForTesting(level: 0.87, state: .charging)
        XCTAssertEqual(service.batteryInfo.formattedPercentage, "87%")
        XCTAssertEqual(service.batteryInfo.state, .charging)
        XCTAssertEqual(service.batteryInfo.statusDescription, "87% • Charging")
        
        service.updateForTesting(level: 0.45, state: .onBattery)
        XCTAssertEqual(service.batteryInfo.formattedPercentage, "45%")
        XCTAssertEqual(service.batteryInfo.state, .onBattery)
        XCTAssertEqual(service.batteryInfo.statusDescription, "45% • On Battery")
        
        service.updateForTesting(level: nil, state: .unavailable)
        XCTAssertEqual(service.batteryInfo.formattedPercentage, "Unavailable")
        XCTAssertEqual(service.batteryInfo.statusDescription, "Battery: Unavailable")
    }
    
    // MARK: - 26. Forced Route Test Dispatch Lifecycle Test
    @MainActor
    func testForcedRouteTestDispatchLifecycle() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let vm = DMeshViewModel(nodeId: "NODE-A7F2", storageDirectory: tempDir)
        
        // 1. When disabled, route test does not dispatch
        vm.isForcedRelayEnabled = false
        vm.sendForcedRouteTest()
        XCTAssertEqual(vm.lastRouteTestResult, "Forced relay test mode is disabled")
        
        // 2. When enabled but relay is not connected
        vm.isForcedRelayEnabled = true
        vm.forcedRelayTargetNodeId = "NODE-B3F1"
        XCTAssertFalse(vm.isForcedRelayAvailable)
        vm.sendForcedRouteTest()
        XCTAssertEqual(vm.lastRouteTestResult, "Relay unavailable: NODE-B3F1 not connected")
    }
    
    // MARK: - 27. In-Memory Transport Connectivity and Link Isolation
    func testInMemoryTransportLinksAndIsolation() throws {
        let registry = InMemoryNetworkRegistry()
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A")
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B")
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station")
        
        let tA = InMemoryTransport(localNode: nodeA, network: registry)
        let tB = InMemoryTransport(localNode: nodeB, network: registry)
        let tR = InMemoryTransport(localNode: nodeR, network: registry)
        
        try tA.start()
        try tB.start()
        try tR.start()
        
        defer {
            tA.stop()
            tB.stop()
            tR.stop()
        }
        
        // Link A <-> B and B <-> R, but NOT A <-> R
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        XCTAssertTrue(registry.isLinked(from: "NODE-A", to: "NODE-B"))
        XCTAssertTrue(registry.isLinked(from: "NODE-B", to: "NODE-RESCUE"))
        XCTAssertFalse(registry.isLinked(from: "NODE-A", to: "NODE-RESCUE"))
        
        // A can send to B
        let testData = "PING".data(using: .utf8)!
        XCTAssertNoThrow(try tA.send(data: testData, to: nodeB))
        
        // B can send to R
        XCTAssertNoThrow(try tB.send(data: testData, to: nodeR))
        
        // A CANNOT directly send to R (throws link error)
        XCTAssertThrowsError(try tA.send(data: testData, to: nodeR)) { error in
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, "InMemoryTransport")
            XCTAssertEqual(nsError.code, 403)
        }
    }
    
    // MARK: - 28. In-Memory Multi-Hop Simulation Runner Execution
    func testMultiHopSimulationRunnerExecution() throws {
        let registry = InMemoryNetworkRegistry()
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay)
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim_R_\(UUID().uuidString)")
        
        defer {
            try? FileManager.default.removeItem(at: tempDirA)
            try? FileManager.default.removeItem(at: tempDirB)
            try? FileManager.default.removeItem(at: tempDirR)
        }
        
        let transportA = InMemoryTransport(localNode: nodeA, network: registry)
        let transportB = InMemoryTransport(localNode: nodeB, network: registry)
        let transportRescue = InMemoryTransport(localNode: nodeR, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: transportA, storageDirectory: tempDirA)
        let engineB = MeshEngine(localNode: nodeB, transport: transportB, storageDirectory: tempDirB)
        let engineRescue = MeshEngine(localNode: nodeR, transport: transportRescue, storageDirectory: tempDirR)
        
        try engineA.start()
        try engineB.start()
        try engineRescue.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineRescue.stop()
        }
        
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeR, isConnected: true)
        
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        let routeBtoRescue = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineA.routingEngine.processRouteAdvertisement(routeBtoRescue, fromNeighbor: nodeB)
        
        engineRescue.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        let routeBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)])
        engineRescue.routingEngine.processRouteAdvertisement(routeBtoA, fromNeighbor: nodeB)
        
        var packetReceivedAtRescue: DMeshPacket?
        engineRescue.onPacketReceived = { pkt in
            packetReceivedAtRescue = pkt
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
        
        let sentPacket = try engineA.send(
            payload: "[TEST] Multi-hop SOS",
            destination: "NODE-RESCUE",
            messageType: .sos,
            priority: .critical
        )
        
        Thread.sleep(forTimeInterval: 0.1)
        
        transferLock.lock()
        let transfers = capturedTransfers
        transferLock.unlock()
        
        let sosTransfers = transfers.filter { $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId }
        let ackTransfers = transfers.filter { $0.packet.messageType == .ack && $0.packet.payload == "ACK:\(sentPacket.messageId)" }
        
        var forwardNodes: [String] = ["NODE-A"]
        for hop in sosTransfers { forwardNodes.append(hop.recipient) }
        
        var ackNodes: [String] = ["NODE-RESCUE"]
        for hop in ackTransfers { ackNodes.append(hop.recipient) }
        
        // Multi-hop verification:
        XCTAssertEqual(forwardNodes, ["NODE-A", "NODE-B", "NODE-RESCUE"])
        XCTAssertEqual(ackNodes, ["NODE-RESCUE", "NODE-B", "NODE-A"])
        
        XCTAssertNotNil(packetReceivedAtRescue)
        XCTAssertEqual(packetReceivedAtRescue?.hopCount, 1)
        XCTAssertEqual(packetReceivedAtRescue?.ttl, 7)
        
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        XCTAssertEqual(recordA?.status, .delivered)
    }
    
    // MARK: - 29. In-Memory Multi-Hop Link Severing and Route Failure Handling
    func testMultiHopRoutingFailureWhenLinkSevered() throws {
        let registry = InMemoryNetworkRegistry()
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A")
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B")
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station")
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_fail_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_fail_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_fail_R_\(UUID().uuidString)")
        
        defer {
            try? FileManager.default.removeItem(at: tempDirA)
            try? FileManager.default.removeItem(at: tempDirB)
            try? FileManager.default.removeItem(at: tempDirR)
        }
        
        let tA = InMemoryTransport(localNode: nodeA, network: registry)
        let tB = InMemoryTransport(localNode: nodeB, network: registry)
        let tR = InMemoryTransport(localNode: nodeR, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: tA, storageDirectory: tempDirA)
        let engineB = MeshEngine(localNode: nodeB, transport: tB, storageDirectory: tempDirB)
        let engineR = MeshEngine(localNode: nodeR, transport: tR, storageDirectory: tempDirR)
        
        try engineA.start()
        try engineB.start()
        try engineR.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineR.stop()
        }
        
        // Link A <-> B ONLY (B <-> R is broken/absent)
        registry.addLink(between: "NODE-A", and: "NODE-B")
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        // Even if A attempts to route to RESCUE via B:
        let adBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        var packetDeliveredAtRescue = false
        engineR.onPacketReceived = { _ in
            packetDeliveredAtRescue = true
        }
        
        let sentPacket = try engineA.send(payload: "SOS No Route", destination: "NODE-RESCUE", messageType: .sos, priority: .critical)
        
        Thread.sleep(forTimeInterval: 0.1)
        
        // Packet reached B, but B cannot forward to Rescue because no link/route exists
        XCTAssertFalse(packetDeliveredAtRescue)
        
        // B should store it in store-and-forward queue
        let queuedAtB = engineB.messageStore.pendingMessages().count
        XCTAssertEqual(queuedAtB, 1)
        
        // A's message must NOT be delivered
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        XCTAssertNotEqual(recordA?.status, .delivered)
    }
    
    // MARK: - 32. Multi-Process Local Socket Topology Verification
    func testLocalSocketTopologyPortAndLinkRules() {
        XCTAssertEqual(LocalSocketTopology.port(for: "NODE-A"), 52001)
        XCTAssertEqual(LocalSocketTopology.port(for: "NODE-B"), 52002)
        XCTAssertEqual(LocalSocketTopology.port(for: "NODE-RESCUE"), 52003)
        XCTAssertNil(LocalSocketTopology.port(for: "NODE-UNKNOWN"))
        
        // Allowed bidirectional links
        XCTAssertTrue(LocalSocketTopology.isLinkAllowed(from: "NODE-A", to: "NODE-B"))
        XCTAssertTrue(LocalSocketTopology.isLinkAllowed(from: "NODE-B", to: "NODE-A"))
        XCTAssertTrue(LocalSocketTopology.isLinkAllowed(from: "NODE-B", to: "NODE-RESCUE"))
        XCTAssertTrue(LocalSocketTopology.isLinkAllowed(from: "NODE-RESCUE", to: "NODE-B"))
        
        // Strictly prohibited direct link: NODE-A <-> NODE-RESCUE
        XCTAssertFalse(LocalSocketTopology.isLinkAllowed(from: "NODE-A", to: "NODE-RESCUE"), "Direct NODE-A -> NODE-RESCUE link must be prohibited")
        XCTAssertFalse(LocalSocketTopology.isLinkAllowed(from: "NODE-RESCUE", to: "NODE-A"), "Direct NODE-RESCUE -> NODE-A link must be prohibited")
        
        let neighborsA = LocalSocketTopology.configuredNeighbors(for: "NODE-A")
        XCTAssertEqual(neighborsA.count, 1)
        XCTAssertEqual(neighborsA.first?.id, "NODE-B")
        
        let neighborsB = LocalSocketTopology.configuredNeighbors(for: "NODE-B")
        let bIds = Set(neighborsB.map(\.id))
        XCTAssertEqual(bIds, ["NODE-A", "NODE-RESCUE"])
    }
    
    // MARK: - 33. Local Socket Direct Link Send/Receive
    func testLocalSocketTransportDirectLinkSendReceive() throws {
        final class TestSocketDelegate: TransportDelegate, @unchecked Sendable {
            let lock = NSLock()
            var receivedPackets: [(Data, DMeshNode)] = []
            
            func transport(_ transport: TransportProtocol, didDiscoverNode node: DMeshNode) {}
            func transport(_ transport: TransportProtocol, didLoseNode node: DMeshNode) {}
            func transport(_ transport: TransportProtocol, didChangeState state: DMeshConnectionState, forNode node: DMeshNode) {}
            func transport(_ transport: TransportProtocol, didReceiveData data: Data, fromNode node: DMeshNode) {
                lock.lock()
                defer { lock.unlock() }
                receivedPackets.append((data, node))
            }
        }
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay)
        
        let transportA = LocalSocketTransport(localNode: nodeA, port: 52001)
        let transportB = LocalSocketTransport(localNode: nodeB, port: 52002)
        
        let delegateB = TestSocketDelegate()
        transportB.delegate = delegateB
        
        try transportA.start()
        try transportB.start()
        
        defer {
            transportA.stop()
            transportB.stop()
        }
        
        let testPayload = "HELLO_UDP_SOCKET".data(using: .utf8)!
        try transportA.send(data: testPayload, to: nodeB)
        
        let expectation = XCTestExpectation(description: "Receive UDP packet at Node B")
        DispatchQueue.global().async {
            for _ in 0..<20 {
                delegateB.lock.lock()
                let count = delegateB.receivedPackets.count
                delegateB.lock.unlock()
                if count > 0 {
                    expectation.fulfill()
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        
        wait(for: [expectation], timeout: 2.0)
        
        delegateB.lock.lock()
        defer { delegateB.lock.unlock() }
        XCTAssertEqual(delegateB.receivedPackets.count, 1)
        XCTAssertEqual(delegateB.receivedPackets.first?.0, testPayload)
        XCTAssertEqual(delegateB.receivedPackets.first?.1.id, "NODE-A")
    }
    
    // MARK: - 34. Local Socket Prohibited Direct Link Rejection
    func testLocalSocketTransportRejectionOfProhibitedDirectLink() throws {
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor)
        let nodeRescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        let transportA = LocalSocketTransport(localNode: nodeA, port: 52001)
        try transportA.start()
        defer {
            transportA.stop()
        }
        
        let testPayload = "DIRECT_RESCUE_PROHIBITED".data(using: .utf8)!
        XCTAssertThrowsError(try transportA.send(data: testPayload, to: nodeRescue)) { error in
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, "LocalSocketTransport")
            XCTAssertEqual(nsError.code, 403)
        }
    }
    
    // MARK: - 35. Three-Hop Network Evaluation (A -> B -> C -> RESCUE)
    func testThreeHopEvaluationViaInMemoryTransport() throws {
        let registry = InMemoryNetworkRegistry()
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay)
        let nodeC = DMeshNode(id: "NODE-C", displayName: "Relay C", nodeType: .relay)
        let nodeRescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim3_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim3_B_\(UUID().uuidString)")
        let tempDirC = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim3_C_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_sim3_R_\(UUID().uuidString)")
        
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
        
        try engineA.start()
        try engineB.start()
        try engineC.start()
        try engineRescue.start()
        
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
        
        // Assert absence of shortcut links
        XCTAssertFalse(registry.isLinked(from: "NODE-A", to: "NODE-C"))
        XCTAssertFalse(registry.isLinked(from: "NODE-A", to: "NODE-RESCUE"))
        XCTAssertFalse(registry.isLinked(from: "NODE-B", to: "NODE-RESCUE"))
        
        // Configure direct neighbors
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        engineC.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineC.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        
        engineRescue.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        // Propagate routes to RESCUE:
        let adCtoB = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineB.routingEngine.processRouteAdvertisement(adCtoB, fromNeighbor: nodeC)
        
        let adBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)])
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        // Propagate reverse routes to A:
        let adBtoC = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)])
        engineC.routingEngine.processRouteAdvertisement(adBtoC, fromNeighbor: nodeB)
        
        let adCtoR = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 2)])
        engineRescue.routingEngine.processRouteAdvertisement(adCtoR, fromNeighbor: nodeC)
        
        var capturedTransfers: [(sender: String, recipient: String, packet: DMeshPacket)] = []
        let transferLock = NSLock()
        registry.onPacketTransferred = { sender, recipient, data in
            if let packet = try? DMeshPacket.decode(from: data) {
                transferLock.lock()
                capturedTransfers.append((sender, recipient, packet))
                transferLock.unlock()
            }
        }
        
        let sentPacket = try engineA.send(
            payload: "[TEST] 3-Hop Multi-Hop SOS",
            destination: "NODE-RESCUE",
            messageType: .sos,
            priority: .critical
        )
        
        Thread.sleep(forTimeInterval: 0.15)
        
        transferLock.lock()
        let transfers = capturedTransfers
        transferLock.unlock()
        
        let sosTransfers = transfers.filter { $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId }
        let ackTransfers = transfers.filter { $0.packet.messageType == .ack && $0.packet.payload == "ACK:\(sentPacket.messageId)" }
        
        // Forward path must be exactly 3 hops across 4 nodes: A -> B -> C -> RESCUE
        XCTAssertEqual(sosTransfers.count, 3)
        XCTAssertEqual(sosTransfers[0].sender, "NODE-A")
        XCTAssertEqual(sosTransfers[0].recipient, "NODE-B")
        XCTAssertEqual(sosTransfers[1].sender, "NODE-B")
        XCTAssertEqual(sosTransfers[1].recipient, "NODE-C")
        XCTAssertEqual(sosTransfers[2].sender, "NODE-C")
        XCTAssertEqual(sosTransfers[2].recipient, "NODE-RESCUE")
        
        // TTL and hop count progression
        XCTAssertEqual(sosTransfers[0].packet.ttl, 8)
        XCTAssertEqual(sosTransfers[0].packet.hopCount, 0)
        XCTAssertEqual(sosTransfers[1].packet.ttl, 7)
        XCTAssertEqual(sosTransfers[1].packet.hopCount, 1)
        XCTAssertEqual(sosTransfers[2].packet.ttl, 6)
        XCTAssertEqual(sosTransfers[2].packet.hopCount, 2)
        
        // ACK path must be exactly 3 hops: RESCUE -> C -> B -> A
        XCTAssertEqual(ackTransfers.count, 3)
        XCTAssertEqual(ackTransfers[0].sender, "NODE-RESCUE")
        XCTAssertEqual(ackTransfers[0].recipient, "NODE-C")
        XCTAssertEqual(ackTransfers[1].sender, "NODE-C")
        XCTAssertEqual(ackTransfers[1].recipient, "NODE-B")
        XCTAssertEqual(ackTransfers[2].sender, "NODE-B")
        XCTAssertEqual(ackTransfers[2].recipient, "NODE-A")
        
        // Origin node confirms delivered status upon receiving ACK
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        XCTAssertEqual(recordA?.status, .delivered)
    }
    
    // MARK: - 36. TTL Expiration Drop Evaluation (A -> B -> C -X-> RESCUE)
    func testTTLExpirationDropsPacketBeforeRescueDelivery() throws {
        let registry = InMemoryNetworkRegistry()
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay)
        let nodeC = DMeshNode(id: "NODE-C", displayName: "Relay C", nodeType: .relay)
        let nodeRescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_ttl_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_ttl_B_\(UUID().uuidString)")
        let tempDirC = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_ttl_C_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test_ttl_R_\(UUID().uuidString)")
        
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
        
        try engineA.start()
        try engineB.start()
        try engineC.start()
        try engineRescue.start()
        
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
        
        // Configure direct neighbors
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        engineC.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineC.routingEngine.updateDirectNeighbor(nodeRescue, isConnected: true)
        
        engineRescue.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        // Propagate routes to RESCUE:
        let adCtoB = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineB.routingEngine.processRouteAdvertisement(adCtoB, fromNeighbor: nodeC)
        
        let adBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)])
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        var packetDeliveredAtRescue = false
        engineRescue.onPacketReceived = { _ in
            packetDeliveredAtRescue = true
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
        
        // Send SOS with initial TTL = 2
        let sentPacket = try engineA.send(
            payload: "[TEST] Expiring SOS Packet",
            destination: "NODE-RESCUE",
            messageType: .sos,
            priority: .critical,
            ttl: 2
        )
        
        Thread.sleep(forTimeInterval: 0.15)
        
        transferLock.lock()
        let transfers = capturedTransfers
        transferLock.unlock()
        
        let sosTransfers = transfers.filter { $0.packet.messageType == .sos && $0.packet.messageId == sentPacket.messageId }
        let ackTransfers = transfers.filter { $0.packet.messageType == .ack && $0.packet.payload == "ACK:\(sentPacket.messageId)" }
        
        // Packet traversed Leg 1 (A -> B) and Leg 2 (B -> C)
        XCTAssertEqual(sosTransfers.count, 2)
        XCTAssertEqual(sosTransfers[0].sender, "NODE-A")
        XCTAssertEqual(sosTransfers[0].recipient, "NODE-B")
        XCTAssertEqual(sosTransfers[0].packet.ttl, 2)
        
        XCTAssertEqual(sosTransfers[1].sender, "NODE-B")
        XCTAssertEqual(sosTransfers[1].recipient, "NODE-C")
        XCTAssertEqual(sosTransfers[1].packet.ttl, 1)
        
        // Node C dropped packet due to TTL exhaustion: Leg 3 (C -> RESCUE) must NOT exist
        let reachedRescue = sosTransfers.contains { $0.recipient == "NODE-RESCUE" }
        XCTAssertFalse(reachedRescue, "Packet must not be forwarded to NODE-RESCUE when TTL expires")
        
        // Rescue never received delivered packet
        XCTAssertFalse(packetDeliveredAtRescue, "NODE-RESCUE must not receive delivered packet")
        
        // No return ACK was ever generated
        XCTAssertTrue(ackTransfers.isEmpty, "No ACK should be generated for expired packet")
        
        // Message at originator A must not be marked delivered
        let recordA = engineA.messageStore.getRecord(messageId: sentPacket.messageId)
        XCTAssertNotEqual(recordA?.status, .delivered)
    }
    
    // MARK: - 37. Phase 4.4: Duplicate Packet Detection and Drop via InMemoryTransport
    func testDuplicatePacketDetectionAndDropViaInMemoryTransport() throws {
        let registry = InMemoryNetworkRegistry()
        
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor (A)", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay (B)", nodeType: .relay)
        let nodeRescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        
        let tempDirA = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test37_A_\(UUID().uuidString)")
        let tempDirB = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test37_B_\(UUID().uuidString)")
        let tempDirR = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_test37_R_\(UUID().uuidString)")
        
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
        
        try engineA.start()
        try engineB.start()
        try engineRescue.start()
        
        defer {
            engineA.stop()
            engineB.stop()
            engineRescue.stop()
        }
        
        // Linear topology: A <-> B <-> RESCUE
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
        
        var rescueDeliveredPackets: [DMeshPacket] = []
        let rescueLock = NSLock()
        engineRescue.onPacketReceived = { (packet: DMeshPacket) in
            rescueLock.lock()
            rescueDeliveredPackets.append(packet)
            rescueLock.unlock()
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
        
        // Step 1: Send original SOS packet from NODE-A to NODE-RESCUE
        let sentPacket = try engineA.send(
            payload: "[TEST] Original SOS Packet",
            destination: "NODE-RESCUE",
            messageType: .sos,
            priority: .critical,
            ttl: 5
        )
        
        Thread.sleep(forTimeInterval: 0.15)
        
        // Verify original packet delivered to rescue
        rescueLock.lock()
        XCTAssertEqual(rescueDeliveredPackets.count, 1)
        XCTAssertEqual(rescueDeliveredPackets.first?.messageId, sentPacket.messageId)
        rescueLock.unlock()
        
        transferLock.lock()
        let bToRescueBeforeReplay = capturedTransfers.filter {
            $0.sender == "NODE-B" && $0.recipient == "NODE-RESCUE" && $0.packet.messageId == sentPacket.messageId && $0.packet.messageType == .sos
        }.count
        transferLock.unlock()
        XCTAssertEqual(bToRescueBeforeReplay, 1, "Original packet must be forwarded exactly once from B to RESCUE")
        
        // Verify engine B's duplicate detector already remembers the original packet
        XCTAssertTrue(engineB.duplicateDetector.isDuplicate(messageId: sentPacket.messageId), "Engine B duplicate detector must record seen messageId")
        
        // Step 2: Deliberately inject/replay identical packet into NODE-B
        let rawPacketData = try sentPacket.encode()
        try registry.send(data: rawPacketData, from: nodeA, to: nodeB)
        
        Thread.sleep(forTimeInterval: 0.15)
        
        // Step 3: Verify NODE-B did NOT forward duplicate to NODE-RESCUE
        transferLock.lock()
        let bToRescueAfterReplay = capturedTransfers.filter {
            $0.sender == "NODE-B" && $0.recipient == "NODE-RESCUE" && $0.packet.messageId == sentPacket.messageId && $0.packet.messageType == .sos
        }.count
        transferLock.unlock()
        
        XCTAssertEqual(bToRescueAfterReplay, 1, "Duplicate packet must NOT be forwarded again from B to RESCUE")
        
        // Verify NODE-RESCUE delivery count remains 1
        rescueLock.lock()
        XCTAssertEqual(rescueDeliveredPackets.count, 1, "NODE-RESCUE must not receive duplicate delivery")
        rescueLock.unlock()
    }
    
    // MARK: - 38. Phase 4.6: Link Failure Invalidates Routes and Blocks Delivery
    func testLinkFailureInvalidatesRoutesAndPreventsDelivery() throws {
        let result = LinkFailureSimulationRunner.run(silent: true)
        XCTAssertTrue(result.initialRouteDiscovered, "Initial route through NODE-B should exist")
        XCTAssertTrue(result.baselineDeliverySuccess, "Baseline delivery before failure must succeed")
        XCTAssertTrue(result.linkFailureDetected, "Link failure must be reflected in connectedPeers")
        XCTAssertTrue(result.routeInvalidated, "Route through failed node must be invalidated")
        XCTAssertFalse(result.postFailureDelivered, "Packet dispatched during link failure must NOT reach destination")
        XCTAssertTrue(result.isSuccess, "Link failure simulation evaluation must pass")
    }
    
    // MARK: - 39. Phase 4.7: Route Recovery Re-establishes Paths and Completes Delivery
    func testRouteRecoveryRebuildsRoutesAndCompletesDelivery() throws {
        let result = RouteRecoverySimulationRunner.run(silent: true)
        XCTAssertTrue(result.initialRoute, "Initial route must be established")
        XCTAssertTrue(result.initialDelivery, "Initial baseline delivery must succeed")
        XCTAssertTrue(result.linkFailure, "Link failure must be recognized")
        XCTAssertTrue(result.oldRouteInvalidated, "Old route must be purged upon disconnection")
        XCTAssertTrue(result.nodeRestored, "Node must reconnect successfully")
        XCTAssertTrue(result.routeRediscovered, "Route advertisements must re-establish route through recovered node")
        XCTAssertTrue(result.postRecoveryDelivery, "Message sent after recovery must reach destination")
        XCTAssertTrue(result.postRecoveryACK, "Delivery confirmation ACK must return to originator")
        XCTAssertTrue(result.isSuccess, "Route recovery simulation evaluation must pass")
    }
    
    // MARK: - 40. Phase 4.8: Store-and-Forward Queues Without Route and Drains Upon Recovery
    func testStoreAndForwardBuffersMessageAndDrainsOnRouteRestoration() throws {
        let result = StoreAndForwardSimulationRunner.run(silent: true)
        XCTAssertTrue(result.noRouteConfirmed, "Initially destination must have no active route")
        XCTAssertTrue(result.packetStored, "Packet sent without route must enter StoreAndForwardManager")
        XCTAssertTrue(result.notDeliveredWhileOffline, "Packet must not be delivered while topology is disconnected")
        XCTAssertTrue(result.routeRestored, "Route must be successfully restored")
        XCTAssertTrue(result.queuedPacketForwarded, "Draining must forward queued message")
        XCTAssertTrue(result.rescueDelivery, "Queued message must reach destination")
        XCTAssertTrue(result.ackConfirmed, "ACK must confirm delivery back to originator")
        XCTAssertTrue(result.isSuccess, "Store-and-forward evaluation must pass")
    }
    
    // MARK: - 41. Phase 4.10: Performance Evaluator Produces Valid Deterministic Measurements
    func testPerformanceEvaluatorProducesValidMeasurements() throws {
        let result = PerformanceEvaluationRunner.run(silent: true, packetCountPerScenario: 25)
        XCTAssertTrue(result.isSuccess, "All performance evaluation packets must be delivered")
        
        // 1-Hop Assertions
        XCTAssertEqual(result.scenario1Hop.totalPackets, 25)
        XCTAssertEqual(result.scenario1Hop.deliveredPackets, 25)
        XCTAssertEqual(result.scenario1Hop.deliveryRate, 1.0)
        XCTAssertEqual(result.scenario1Hop.averageHops, 0.0)
        XCTAssertGreaterThan(result.scenario1Hop.averageLatencyMs, 0.0)
        XCTAssertGreaterThan(result.scenario1Hop.averageAckRttMs, 0.0)
        
        // 2-Hop Assertions
        XCTAssertEqual(result.scenario2Hop.totalPackets, 25)
        XCTAssertEqual(result.scenario2Hop.deliveredPackets, 25)
        XCTAssertEqual(result.scenario2Hop.deliveryRate, 1.0)
        XCTAssertEqual(result.scenario2Hop.averageHops, 1.0)
        XCTAssertEqual(result.scenario2Hop.averageTtlConsumed, 1.0)
        
        // 3-Hop Assertions
        XCTAssertEqual(result.scenario3Hop.totalPackets, 25)
        XCTAssertEqual(result.scenario3Hop.deliveredPackets, 25)
        XCTAssertEqual(result.scenario3Hop.deliveryRate, 1.0)
        XCTAssertEqual(result.scenario3Hop.averageHops, 2.0)
        XCTAssertEqual(result.scenario3Hop.averageTtlConsumed, 2.0)
    }
    
    // MARK: - 42. Phase 5: Persistent Unique Device Identity
    func testPersistentDeviceIdentityGenerationAndPreservation() throws {
        let suiteName1 = "dmesh.test.identity.device1.\(UUID().uuidString)"
        let suiteName2 = "dmesh.test.identity.device2.\(UUID().uuidString)"
        guard let defaults1 = UserDefaults(suiteName: suiteName1),
              let defaults2 = UserDefaults(suiteName: suiteName2) else {
            XCTFail("Failed to allocate test UserDefaults suites")
            return
        }
        defer {
            defaults1.removePersistentDomain(forName: suiteName1)
            defaults2.removePersistentDomain(forName: suiteName2)
        }
        
        // 1. Two separate devices generate distinct unique IDs
        let idDevice1 = DMeshNode.loadOrCreatePersistentNodeId(for: .survivor, userDefaults: defaults1)
        let idDevice2 = DMeshNode.loadOrCreatePersistentNodeId(for: .relay, userDefaults: defaults2)
        
        XCTAssertTrue(idDevice1.hasPrefix("NODE-"), "Generated ID must follow NODE-XXXX format")
        XCTAssertTrue(idDevice2.hasPrefix("NODE-"), "Generated ID must follow NODE-XXXX format")
        XCTAssertNotEqual(idDevice1, idDevice2, "Two distinct devices must NOT receive the same node ID")
        
        // 2. The same device retains the same ID across subsequent app launches
        let reloadedId1 = DMeshNode.loadOrCreatePersistentNodeId(for: .survivor, userDefaults: defaults1)
        let reloadedId2 = DMeshNode.loadOrCreatePersistentNodeId(for: .relay, userDefaults: defaults2)
        XCTAssertEqual(idDevice1, reloadedId1, "Device 1 must retain its persistent node ID across restarts")
        XCTAssertEqual(idDevice2, reloadedId2, "Device 2 must retain its persistent node ID across restarts")
        
        // 3. NODE-RESCUE identity is preserved unconditionally
        let rescueId = DMeshNode.loadOrCreatePersistentNodeId(for: .rescueStation, userDefaults: defaults1)
        XCTAssertEqual(rescueId, "NODE-RESCUE", "Rescue station must always preserve NODE-RESCUE identity")
    }

    // MARK: - Relay toggle: a node with relaying disabled must not forward others' packets
    func testRelayDisabledNodeDoesNotForward() throws {
        let registry = InMemoryNetworkRegistry()
        let nodeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay)
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation)
        let dirs = (0..<3).map { _ in FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_relayoff_\(UUID().uuidString)") }
        defer { dirs.forEach { try? FileManager.default.removeItem(at: $0) } }

        let engineA = MeshEngine(localNode: nodeA, transport: InMemoryTransport(localNode: nodeA, network: registry), storageDirectory: dirs[0])
        let engineB = MeshEngine(localNode: nodeB, transport: InMemoryTransport(localNode: nodeB, network: registry), storageDirectory: dirs[1])
        let engineR = MeshEngine(localNode: nodeR, transport: InMemoryTransport(localNode: nodeR, network: registry), storageDirectory: dirs[2])
        try engineA.start(); try engineB.start(); try engineR.start()
        defer { engineA.stop(); engineB.stop(); engineR.stop() }

        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeR, isConnected: true)
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineA.routingEngine.processRouteAdvertisement(
            DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)]),
            fromNeighbor: nodeB)

        engineB.isRelayEnabled = false
        var receivedAtRescue = false
        engineR.onPacketReceived = { _ in receivedAtRescue = true }

        _ = try engineA.send(payload: "relay-off test", destination: "NODE-RESCUE", messageType: .sos, priority: .critical)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertFalse(receivedAtRescue, "A node with relaying disabled must not forward packets for others")

        engineB.isRelayEnabled = true
        engineR.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineR.routingEngine.processRouteAdvertisement(
            DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)]),
            fromNeighbor: nodeB)
        let relayed = try engineA.send(payload: "relay-on test", destination: "NODE-RESCUE", messageType: .sos, priority: .critical)
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertTrue(receivedAtRescue, "With relaying re-enabled the packet must reach the rescue station")

        // The sender must learn how many relays the message actually used (1: NODE-B)
        let delivered = engineA.deliveryLog.entries(for: relayed.messageId).first { $0.event == .delivered }
        XCTAssertNotNil(delivered, "ACK must come back to the sender")
        XCTAssertEqual(delivered?.hopCount, 1, "Delivered entry must record 1 relay for an A -> B -> RESCUE path")
    }

    // MARK: - App controls behind every button in the iOS UI
    @MainActor
    func testAppControlsBehindUIButtons() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_ui_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let vm = DMeshViewModel(nodeId: "NODE-UI01", displayName: "UI test", storageDirectory: dir)

        // SOS: category + head-count + details end up in the payload, as a critical SOS to the rescue station
        XCTAssertTrue(vm.sendSOS(category: "Trapped", people: 3, details: "  2nd floor  "))
        let sos = try XCTUnwrap(vm.messages.first { $0.packet.messageType == .sos })
        XCTAssertEqual(sos.packet.payload, "[TRAPPED] 3 people. 2nd floor")
        XCTAssertEqual(sos.packet.destinationNode, "NODE-RESCUE")
        XCTAssertEqual(sos.packet.priority, .critical)
        XCTAssertEqual(vm.activeOutgoingSOS?.id, sos.id)
        XCTAssertNotNil(vm.notice)
        XCTAssertTrue(vm.sendSOS(category: "Medical", people: 1, details: ""))
        XCTAssertTrue(vm.messages.contains { $0.packet.payload == "[MEDICAL] 1 person" })

        // Hide active SOS
        vm.dismissActiveSOS()
        XCTAssertNil(vm.activeOutgoingSOS)

        // Compose: empty text is rejected, real text is sent to the chosen destination
        XCTAssertFalse(vm.sendText("   ", to: "*"))
        XCTAssertTrue(vm.sendText("Water at the school gate", to: "*"))
        XCTAssertTrue(vm.messages.contains { $0.packet.payload == "Water at the school gate" && $0.packet.destinationNode == "*" })

        // Share location without a GPS fix must refuse and explain, not crash or send nothing silently
        if vm.locationService.lastKnownLocation == nil && vm.lastKnownLocation == nil {
            vm.notice = nil
            XCTAssertFalse(vm.shareLocation())
            XCTAssertNotNil(vm.notice)
        }
        // ...and with a fix it sends a location packet
        vm.lastKnownLocation = DMeshLocation(latitude: 12.9692, longitude: 79.1559, accuracy: 8)
        XCTAssertTrue(vm.shareLocation())
        XCTAssertTrue(vm.messages.contains { $0.packet.payload.hasPrefix("[LOCATION]") && $0.packet.location != nil })

        // Relay toggle reaches the engine
        vm.isRelayEnabled = false
        XCTAssertFalse(vm.meshEngine.isRelayEnabled)
        vm.isRelayEnabled = true
        XCTAssertTrue(vm.meshEngine.isRelayEnabled)

        // No route known yet
        XCTAssertNil(vm.routeToRescue)

        // Mesh toggle off then on
        vm.start()
        vm.setMeshEnabled(false)
        XCTAssertFalse(vm.isMeshEnabled)
        XCTAssertFalse(vm.isRunning)
        vm.notice = nil
        vm.refreshNetwork()
        XCTAssertEqual(vm.notice, "Turn mesh networking on first")
        vm.setMeshEnabled(true)
        XCTAssertTrue(vm.isMeshEnabled)
        XCTAssertTrue(vm.isRunning)
        vm.refreshNetwork()
        XCTAssertNotNil(vm.notice)
        vm.setMeshEnabled(false)
    }
}

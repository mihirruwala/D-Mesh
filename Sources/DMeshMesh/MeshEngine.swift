import Foundation
import DMeshCore
import DMeshPersistence

public final class MeshEngine: NSObject, TransportDelegate, @unchecked Sendable {
    public let localNode: DMeshNode
    public let transport: TransportProtocol
    public let topologyManager: TopologyManager
    public let routingEngine: RoutingEngine
    public let duplicateDetector: DuplicateDetector
    public let forwardingEngine: ForwardingEngine
    public let storeAndForwardManager: StoreAndForwardManager
    public let messageStore: MessageStore
    public let deliveryLog: DeliveryLog
    public let nodeStore: NodeStore
    
    // Callbacks for presentation / application layer
    /// When false, this node still sends and receives its own traffic but does not pass on packets for others.
    public var isRelayEnabled: Bool = true
    public var onPacketReceived: ((DMeshPacket) -> Void)?
    public var onDeliveryStatusChanged: ((String, DMeshDeliveryStatus) -> Void)?
    public var onPeersUpdated: (([DMeshNode]) -> Void)?
    
    private let lock = NSLock()
    private var isRunning = false
    
    public init(
        localNode: DMeshNode,
        transport: TransportProtocol,
        storageDirectory: URL? = nil
    ) {
        self.localNode = localNode
        self.transport = transport
        
        let msgStore = MessageStore(storageDirectory: storageDirectory)
        let delLog = DeliveryLog(storageDirectory: storageDirectory)
        let nStore = NodeStore(storageDirectory: storageDirectory)
        
        let topo = TopologyManager()
        topo.registerLocalNode(localNode)
        
        let routing = RoutingEngine(topologyManager: topo)
        let dupDetector = DuplicateDetector()
        let forwarding = ForwardingEngine(localNode: localNode, duplicateDetector: dupDetector, routingEngine: routing)
        let saf = StoreAndForwardManager(messageStore: msgStore)
        
        self.topologyManager = topo
        self.routingEngine = routing
        self.duplicateDetector = dupDetector
        self.forwardingEngine = forwarding
        self.storeAndForwardManager = saf
        self.messageStore = msgStore
        self.deliveryLog = delLog
        self.nodeStore = nStore
        
        super.init()
        self.transport.delegate = self
    }
    
    public func start() throws {
        lock.lock()
        isRunning = true
        lock.unlock()
        
        try transport.start()
        startPeriodicMaintenance()
        DMeshLogger.shared.connection("MeshEngine online for node \(localNode.id)")
    }
    
    public func stop() {
        lock.lock()
        isRunning = false
        lock.unlock()
        
        transport.stop()
        DMeshLogger.shared.connection("MeshEngine offline for node \(localNode.id)")
    }
    
    // MARK: - Sending Messages
    @discardableResult
    public func send(
        payload: String,
        destination: String,
        messageType: DMeshMessageType = .message,
        priority: DMeshPriority = .routine,
        location: DMeshLocation? = nil,
        ttl: Int = 8
    ) throws -> DMeshPacket {
        let packet = DMeshPacket(
            messageId: UUID().uuidString.prefix(8).uppercased(),
            sourceNode: localNode.id,
            destinationNode: destination,
            messageType: messageType,
            priority: priority,
            timestamp: Date(),
            ttl: ttl,
            hopCount: 0,
            payload: payload,
            location: location
        )
        
        // Mark locally seen so we don't re-process our own packet
        duplicateDetector.markSeen(messageId: packet.messageId)
        
        // Save initial status
        messageStore.save(packet: packet, status: .created)
        deliveryLog.record(
            messageId: packet.messageId,
            sourceNode: localNode.id,
            destinationNode: destination,
            event: .created,
            hopCount: 0
        )
        
        if destination == "*" {
            // Broadcast packet
            messageStore.updateStatus(messageId: packet.messageId, status: .forwarded)
            deliveryLog.record(messageId: packet.messageId, sourceNode: localNode.id, destinationNode: "*", event: .forwarded, hopCount: 0)
            onDeliveryStatusChanged?(packet.messageId, .forwarded)
            
            let data = try packet.encode()
            try transport.broadcast(data: data)
            return packet
        }
        
        // Route lookup
        if let nextHop = routingEngine.nextHop(forDestination: destination) {
            do {
                messageStore.updateStatus(messageId: packet.messageId, status: .forwarded)
                deliveryLog.record(messageId: packet.messageId, sourceNode: localNode.id, destinationNode: destination, event: .forwarded, hopCount: 0, details: "Sent to next hop \(nextHop.id)")
                DMeshLogger.shared.routing("[FORWARD] Packet \(packet.messageId) from \(localNode.id) forwarded to \(nextHop.id) toward \(destination) (TTL: \(packet.ttl), Hops: \(packet.hopCount))")
                onDeliveryStatusChanged?(packet.messageId, .forwarded)
                
                let data = try packet.encode()
                try transport.send(data: data, to: nextHop)
            } catch {
                storeAndForwardManager.queueMessage(packet)
                deliveryLog.record(messageId: packet.messageId, sourceNode: localNode.id, destinationNode: destination, event: .queued, hopCount: 0, details: "Direct send failed (\(error.localizedDescription)); queued for retry")
                DMeshLogger.shared.routing("[STORE] Packet \(packet.messageId) stored in store-and-forward queue (no route to \(destination))")
                onDeliveryStatusChanged?(packet.messageId, .queued)
            }
        } else {
            // Queue in Store-and-Forward
            storeAndForwardManager.queueMessage(packet)
            deliveryLog.record(messageId: packet.messageId, sourceNode: localNode.id, destinationNode: destination, event: .queued, hopCount: 0, details: "No active route; stored for retry")
            DMeshLogger.shared.routing("[STORE] Packet \(packet.messageId) stored in store-and-forward queue (no route to \(destination))")
            onDeliveryStatusChanged?(packet.messageId, .queued)
        }
        
        return packet
    }
    
    // MARK: - Route Advertisements
    public func broadcastRouteAdvertisement() {
        let advertisement = routingEngine.generateRouteAdvertisement(localNodeId: localNode.id)
        do {
            let packet = try DMeshPacket.createRouteUpdate(sourceNode: localNode.id, routes: advertisement.routes)
            let data = try packet.encode()
            try transport.broadcast(data: data)
            DMeshLogger.shared.routing("[ROUTE] Broadcasted route advertisement containing \(advertisement.routes.count) routes")
        } catch {
            DMeshLogger.shared.error("Failed to broadcast route advertisement: \(error.localizedDescription)")
        }
    }
    
    // MARK: - TransportDelegate Implementation
    public func transport(_ transport: TransportProtocol, didDiscoverNode node: DMeshNode) {
        nodeStore.upsert(node: node)
        routingEngine.updateDirectNeighbor(node, isConnected: false)
        onPeersUpdated?(transport.connectedPeers)
    }
    
    public func transport(_ transport: TransportProtocol, didLoseNode node: DMeshNode) {
        routingEngine.updateDirectNeighbor(node, isConnected: false)
        onPeersUpdated?(transport.connectedPeers)
    }
    
    public func transport(_ transport: TransportProtocol, didChangeState state: DMeshConnectionState, forNode node: DMeshNode) {
        var updated = node
        updated.connectionState = state
        nodeStore.upsert(node: updated)
        
        let isConnected = (state == .connected)
        routingEngine.updateDirectNeighbor(updated, isConnected: isConnected)
        onPeersUpdated?(transport.connectedPeers)
        
        if isConnected {
            // Flush queue when a link activates
            flushQueuedMessages()
            // Exchange heartbeat/routes
            sendHeartbeat(to: updated)
            broadcastRouteAdvertisement()
        }
    }
    
    public func transport(_ transport: TransportProtocol, didReceiveData data: Data, fromNode node: DMeshNode) {
        do {
            let packet = try DMeshPacket.decode(from: data)
            handleIncomingPacket(packet, fromNode: node)
        } catch {
            DMeshLogger.shared.error("Failed to decode packet from \(node.id): \(error.localizedDescription)")
        }
    }
    
    private func handleIncomingPacket(_ packet: DMeshPacket, fromNode node: DMeshNode) {
        DMeshLogger.shared.receive("Packet [\(packet.messageType.rawValue)] ID: \(packet.messageId) from \(packet.sourceNode) via \(node.id) (Hops: \(packet.hopCount), TTL: \(packet.ttl))")
        
        // Reverse-path route learning:
        // When any packet arrives from a source node via neighbor node, learn path back to sourceNode
        if packet.sourceNode != localNode.id && packet.sourceNode != "*" {
            let ad = DMeshRouteAdvertisement(
                advertisingNodeId: node.id,
                routes: [DMeshRouteItem(destinationId: packet.sourceNode, hopCount: packet.hopCount)]
            )
            routingEngine.processRouteAdvertisement(ad, fromNeighbor: node)
        }
        
        // Handle Heartbeat
        if packet.messageType == .heartbeat {
            duplicateDetector.markSeen(messageId: packet.messageId)
            routingEngine.updateDirectNeighbor(node, isConnected: true)
            return
        }
        
        // Handle Route Updates
        if packet.messageType == .routeUpdate {
            duplicateDetector.markSeen(messageId: packet.messageId)
            if let ad = packet.decodeRouteAdvertisement() {
                routingEngine.processRouteAdvertisement(ad, fromNeighbor: node)
                flushQueuedMessages()
            }
            return
        }
        
        // Handle ACK
        if packet.messageType == .ack {
            if packet.destinationNode == localNode.id {
                handleLocalACK(packet)
                return
            } else {
                // Multi-hop ACK in transit: forward along reverse route
                let result = forwardingEngine.processIncoming(packet: packet)
                switch result {
                case .forwarded(let forwardedACK, let nextHop):
                    guard isRelayEnabled else {
                        DMeshLogger.shared.routing("[RELAY OFF] ACK \(packet.messageId) not relayed (relaying disabled)")
                        return
                    }
                    do {
                        let data = try forwardedACK.encode()
                        try transport.send(data: data, to: nextHop)
                        DMeshLogger.shared.ack("[ACK] Route for ACK \(packet.messageId) dispatched to \(nextHop.id) toward \(packet.destinationNode)")
                    } catch {
                        storeAndForwardManager.queueMessage(forwardedACK)
                    }
                case .duplicate(let id):
                    DMeshLogger.shared.routing("[DUPLICATE] Packet \(id) already processed; dropped")
                case .expired(let id):
                    DMeshLogger.shared.routing("[TTL] Packet \(id) TTL expired at node \(localNode.id); dropped")
                default:
                    break
                }
                return
            }
        }
        
        let result = forwardingEngine.processIncoming(packet: packet)
        switch result {
        case .deliveredLocally(let delivered):
            messageStore.save(packet: delivered, status: .received)
            deliveryLog.record(messageId: delivered.messageId, sourceNode: delivered.sourceNode, destinationNode: localNode.id, event: .received, hopCount: delivered.hopCount)
            onPacketReceived?(delivered)
            
            // Return ACK to sender
            sendACK(for: delivered)
            
        case .forwarded(let forwarded, let nextHop):
            guard isRelayEnabled else {
                DMeshLogger.shared.routing("[RELAY OFF] Packet \(forwarded.messageId) not relayed (relaying disabled)")
                return
            }
            do {
                let data = try forwarded.encode()
                try transport.send(data: data, to: nextHop)
                deliveryLog.record(messageId: forwarded.messageId, sourceNode: forwarded.sourceNode, destinationNode: forwarded.destinationNode, event: .forwarded, hopCount: forwarded.hopCount, details: "Forwarded via \(nextHop.id)")
            } catch {
                storeAndForwardManager.queueMessage(forwarded)
                DMeshLogger.shared.routing("[STORE] Packet \(forwarded.messageId) stored in store-and-forward queue (no route to \(forwarded.destinationNode))")
            }
            
        case .broadcast(let forwarded):
            messageStore.save(packet: packet, status: .received)
            onPacketReceived?(packet)
            guard isRelayEnabled else { return }
            do {
                let data = try forwarded.encode()
                try transport.broadcast(data: data)
            } catch {
                DMeshLogger.shared.error("Failed to broadcast forwarded packet \(forwarded.messageId)")
            }
            
        case .duplicate(let id):
            DMeshLogger.shared.routing("[DUPLICATE] Packet \(id) already processed; dropped")
            
        case .expired(let id):
            deliveryLog.record(messageId: id, sourceNode: packet.sourceNode, destinationNode: packet.destinationNode, event: .expired, hopCount: packet.hopCount)
            DMeshLogger.shared.routing("[TTL] Packet \(id) TTL expired at node \(localNode.id); dropped")
            
        case .queuedNoRoute(let queuedPacket):
            storeAndForwardManager.queueMessage(queuedPacket)
            DMeshLogger.shared.routing("[STORE] Packet \(queuedPacket.messageId) stored in store-and-forward queue (no route to \(queuedPacket.destinationNode))")
            
        case .invalid(let reason):
            DMeshLogger.shared.error("Invalid packet: \(reason)")
        }
    }
    
    private func sendACK(for packet: DMeshPacket) {
        guard packet.messageType != .ack && packet.destinationNode != "*" else { return }
        let ackPacket = forwardingEngine.createACK(for: packet)
        
        do {
            let data = try ackPacket.encode()
            if let nextHop = routingEngine.nextHop(forDestination: packet.sourceNode) {
                try transport.send(data: data, to: nextHop)
                DMeshLogger.shared.ack("[ACK] Route for ACK \(ackPacket.messageId) dispatched to \(nextHop.id) toward \(packet.sourceNode)")
            } else {
                try transport.broadcast(data: data)
                DMeshLogger.shared.ack("[ACK] Route for ACK \(ackPacket.messageId) dispatched to BROADCAST toward \(packet.sourceNode)")
            }
        } catch {
            DMeshLogger.shared.error("Failed to dispatch ACK for \(packet.messageId): \(error.localizedDescription)")
        }
    }
    
    private func handleLocalACK(_ ackPacket: DMeshPacket) {
        // Payload format is "ACK:<originalMessageId>"
        let originalId = ackPacket.payload.replacingOccurrences(of: "ACK:", with: "")
        DMeshLogger.shared.ack("ACK verified for message \(originalId) from \(ackPacket.sourceNode)")
        
        messageStore.updateStatus(messageId: originalId, status: .delivered)
        deliveryLog.record(
            messageId: originalId,
            sourceNode: localNode.id,
            destinationNode: ackPacket.sourceNode,
            event: .delivered,
            hopCount: ackPacket.deliveredHopCount ?? -1,
            details: ackPacket.deliveredHopCount.map { "End-to-end delivery confirmed by ACK · relays: \($0)" }
                ?? "End-to-end delivery confirmed by ACK · relay count unknown"
        )
        onDeliveryStatusChanged?(originalId, .delivered)
    }
    
    private func sendHeartbeat(to peer: DMeshNode) {
        let heartbeat = DMeshPacket(
            messageId: UUID().uuidString.prefix(8).uppercased(),
            sourceNode: localNode.id,
            destinationNode: peer.id,
            messageType: .heartbeat,
            priority: .routine,
            ttl: 1,
            hopCount: 0,
            payload: "HEARTBEAT"
        )
        if let data = try? heartbeat.encode() {
            try? transport.send(data: data, to: peer)
        }
    }
    
    public func flushQueuedMessages() {
        storeAndForwardManager.drainQueue(routingEngine: routingEngine) { [weak self] packet, nextHop in
            guard let self = self else { return }
            let data = try packet.encode()
            try self.transport.send(data: data, to: nextHop)
            DMeshLogger.shared.routing("[FORWARD] Packet \(packet.messageId) from \(packet.sourceNode) forwarded to \(nextHop.id) toward \(packet.destinationNode) (TTL: \(packet.ttl), Hops: \(packet.hopCount))")
        }
    }
    
    private func startPeriodicMaintenance() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while true {
                Thread.sleep(forTimeInterval: 5.0)
                guard let self = self else { break }
                self.lock.lock()
                let running = self.isRunning
                self.lock.unlock()
                if !running { break }
                self.flushQueuedMessages()
            }
        }
    }
}

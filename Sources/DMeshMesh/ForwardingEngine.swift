import Foundation
import DMeshCore

public enum PacketProcessingResult: Sendable {
    case deliveredLocally(DMeshPacket)
    case forwarded(DMeshPacket, nextHop: DMeshNode)
    case broadcast(DMeshPacket)
    case duplicate(String)
    case expired(String)
    case queuedNoRoute(DMeshPacket)
    case invalid(String)
}

public final class ForwardingEngine: @unchecked Sendable {
    public let localNode: DMeshNode
    private let duplicateDetector: DuplicateDetector
    private let routingEngine: RoutingEngineProtocol
    
    public init(
        localNode: DMeshNode,
        duplicateDetector: DuplicateDetector,
        routingEngine: RoutingEngineProtocol
    ) {
        self.localNode = localNode
        self.duplicateDetector = duplicateDetector
        self.routingEngine = routingEngine
    }
    
    public func processIncoming(packet: DMeshPacket) -> PacketProcessingResult {
        // 1. Duplicate check
        if duplicateDetector.isDuplicate(messageId: packet.messageId) {
            DMeshLogger.shared.routing("[DUPLICATE] Packet \(packet.messageId) already processed; dropped")
            return .duplicate(packet.messageId)
        }
        duplicateDetector.markSeen(messageId: packet.messageId)
        
        // 2. Destination check for local delivery
        if packet.destinationNode == localNode.id {
            DMeshLogger.shared.routing("[DELIVERED] Packet \(packet.messageId) reached final destination \(localNode.id)")
            return .deliveredLocally(packet)
        }
        
        // 3. Broadcast handling
        if packet.destinationNode == "*" {
            if let forwardedPacket = packet.decrementedTTL() {
                return .broadcast(forwardedPacket)
            } else {
                return .deliveredLocally(packet)
            }
        }
        
        // 4. TTL check before forwarding
        if packet.ttl <= 1 {
            DMeshLogger.shared.routing("[TTL] Packet \(packet.messageId) TTL expired at node \(localNode.id); dropped")
            return .expired(packet.messageId)
        }
        
        // 5. Decrement TTL and increment hop count
        guard let forwardedPacket = packet.decrementedTTL() else {
            DMeshLogger.shared.routing("[TTL] Packet \(packet.messageId) TTL expired at node \(localNode.id); dropped")
            return .expired(packet.messageId)
        }
        
        // 6. Route selection
        if let nextHop = routingEngine.nextHop(forDestination: packet.destinationNode) {
            DMeshLogger.shared.routing("[FORWARD] Packet \(packet.messageId) from \(packet.sourceNode) forwarded to \(nextHop.id) toward \(packet.destinationNode) (TTL: \(forwardedPacket.ttl), Hops: \(forwardedPacket.hopCount))")
            return .forwarded(forwardedPacket, nextHop: nextHop)
        } else {
            DMeshLogger.shared.routing("[STORE] Packet \(packet.messageId) stored in store-and-forward queue (no route to \(packet.destinationNode))")
            return .queuedNoRoute(forwardedPacket)
        }
    }
    
    public func createACK(for packet: DMeshPacket) -> DMeshPacket {
        return DMeshPacket(
            messageId: UUID().uuidString.prefix(8).uppercased(),
            sourceNode: localNode.id,
            destinationNode: packet.sourceNode,
            messageType: .ack,
            priority: packet.priority,
            timestamp: Date(),
            ttl: 8,
            hopCount: 0,
            payload: "ACK:\(packet.messageId)",
            deliveredHopCount: packet.hopCount
        )
    }
}

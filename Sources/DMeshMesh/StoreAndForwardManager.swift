import Foundation
import DMeshCore
import DMeshPersistence

public final class StoreAndForwardManager: @unchecked Sendable {
    private let messageStore: MessageStore
    private let lock = NSLock()
    private var isFlushing = false
    
    public init(messageStore: MessageStore) {
        self.messageStore = messageStore
    }
    
    public func queueMessage(_ packet: DMeshPacket) {
        lock.lock()
        defer { lock.unlock() }
        
        messageStore.save(packet: packet, status: .queued)
        DMeshLogger.shared.storeAndForward("Message \(packet.messageId) queued in persistent Store-and-Forward queue")
    }
    
    public func drainQueue(routingEngine: RoutingEngineProtocol, sendHandler: (DMeshPacket, DMeshNode) throws -> Void) {
        lock.lock()
        guard !isFlushing else {
            lock.unlock()
            return
        }
        isFlushing = true
        lock.unlock()
        
        defer {
            lock.lock()
            isFlushing = false
            lock.unlock()
        }
        
        let pending = messageStore.pendingMessages()
        guard !pending.isEmpty else { return }
        
        DMeshLogger.shared.storeAndForward("Evaluating \(pending.count) pending queued messages...")
        
        for record in pending {
            let packet = record.packet
            
            // Check TTL
            if packet.isExpired() {
                messageStore.updateStatus(messageId: packet.messageId, status: .expired)
                DMeshLogger.shared.storeAndForward("Queued message \(packet.messageId) expired in queue")
                continue
            }
            
            // Destination route check
            if let nextHop = routingEngine.nextHop(forDestination: packet.destinationNode) {
                do {
                    try sendHandler(packet, nextHop)
                    messageStore.updateStatus(messageId: packet.messageId, status: .forwarded)
                    DMeshLogger.shared.storeAndForward("Successfully forwarded queued message \(packet.messageId) to \(nextHop.id)")
                } catch {
                    DMeshLogger.shared.error("Failed to forward queued message \(packet.messageId): \(error.localizedDescription)")
                }
            }
        }
    }
}

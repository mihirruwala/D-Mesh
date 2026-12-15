import Foundation
import DMeshCore

public final class DuplicateDetector: @unchecked Sendable {
    private let cacheLimit: Int
    private let ttlSeconds: TimeInterval
    private let lock = NSLock()
    private var seenMessages: [String: Date] = [:]
    
    public init(cacheLimit: Int = 1000, ttlSeconds: TimeInterval = 3600) {
        self.cacheLimit = cacheLimit
        self.ttlSeconds = ttlSeconds
    }
    
    public func isDuplicate(messageId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        
        pruneExpired()
        
        if seenMessages[messageId] != nil {
            return true
        }
        
        seenMessages[messageId] = Date()
        
        if seenMessages.count > cacheLimit {
            // Remove oldest entries
            let sorted = seenMessages.sorted(by: { $0.value < $1.value })
            let excess = seenMessages.count - cacheLimit
            for i in 0..<excess {
                seenMessages.removeValue(forKey: sorted[i].key)
            }
        }
        
        return false
    }
    
    public func markSeen(messageId: String) {
        lock.lock()
        defer { lock.unlock() }
        seenMessages[messageId] = Date()
    }
    
    private func pruneExpired() {
        let now = Date()
        let expiredKeys = seenMessages.filter { now.timeIntervalSince($0.value) > ttlSeconds }.map { $0.key }
        for key in expiredKeys {
            seenMessages.removeValue(forKey: key)
        }
    }
    
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        seenMessages.removeAll()
    }
}

import Foundation
import DMeshCore

public struct PersistedMessageRecord: Codable, Identifiable, Sendable {
    public var id: String { packet.messageId }
    public var packet: DMeshPacket
    public var status: DMeshDeliveryStatus
    public var createdDate: Date
    public var updatedDate: Date
    public var retryCount: Int
    public var nextRetryDate: Date?
    
    public init(
        packet: DMeshPacket,
        status: DMeshDeliveryStatus = .created,
        createdDate: Date = Date(),
        updatedDate: Date = Date(),
        retryCount: Int = 0,
        nextRetryDate: Date? = nil
    ) {
        self.packet = packet
        self.status = status
        self.createdDate = createdDate
        self.updatedDate = updatedDate
        self.retryCount = retryCount
        self.nextRetryDate = nextRetryDate
    }
}

public final class MessageStore: @unchecked Sendable {
    private let storageURL: URL
    private let lock = NSLock()
    private var records: [String: PersistedMessageRecord] = [:]
    
    public init(storageDirectory: URL? = nil) {
        if let dir = storageDirectory {
            self.storageURL = dir.appendingPathComponent("dmesh_messages.json")
        } else {
            let paths = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            let documentsDirectory = paths.first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.storageURL = documentsDirectory.appendingPathComponent("dmesh_messages.json")
        }
        
        loadFromDisk()
    }
    
    private func loadFromDisk() {
        lock.lock()
        defer { lock.unlock() }
        
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .millisecondsSince1970
            let decoded = try decoder.decode([String: PersistedMessageRecord].self, from: data)
            self.records = decoded
            DMeshLogger.shared.storeAndForward("Loaded \(decoded.count) persisted messages from disk")
        } catch {
            DMeshLogger.shared.error("Failed to load persisted messages: \(error.localizedDescription)")
        }
    }
    
    public func saveToDisk() {
        lock.lock()
        defer { lock.unlock() }
        
        do {
            let parentDir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            encoder.dateEncodingStrategy = .millisecondsSince1970
            let data = try encoder.encode(records)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            DMeshLogger.shared.error("Failed to persist messages to disk: \(error.localizedDescription)")
        }
    }
    
    public func save(packet: DMeshPacket, status: DMeshDeliveryStatus) {
        lock.lock()
        let now = Date()
        if var existing = records[packet.messageId] {
            existing.packet = packet
            existing.status = status
            existing.updatedDate = now
            records[packet.messageId] = existing
        } else {
            records[packet.messageId] = PersistedMessageRecord(
                packet: packet,
                status: status,
                createdDate: now,
                updatedDate: now
            )
        }
        lock.unlock()
        saveToDisk()
    }
    
    public func updateStatus(messageId: String, status: DMeshDeliveryStatus) {
        lock.lock()
        guard var record = records[messageId] else {
            lock.unlock()
            return
        }
        // Guard against regressing from terminal state (delivered, failed, expired)
        if record.status == .delivered && (status == .created || status == .queued || status == .forwarded) {
            lock.unlock()
            return
        }
        record.status = status
        record.updatedDate = Date()
        records[messageId] = record
        lock.unlock()
        saveToDisk()
    }
    
    public func getRecord(messageId: String) -> PersistedMessageRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records[messageId]
    }
    
    public func allMessages() -> [PersistedMessageRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Array(records.values).sorted(by: { $0.createdDate > $1.createdDate })
    }
    
    public func pendingMessages() -> [PersistedMessageRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records.values.filter { $0.status == .queued || $0.status == .created }.sorted {
            if $0.packet.priority != $1.packet.priority {
                return $0.packet.priority > $1.packet.priority
            }
            return $0.createdDate < $1.createdDate
        }
    }
    
    public func clear() {
        lock.lock()
        records.removeAll()
        lock.unlock()
        saveToDisk()
    }
}

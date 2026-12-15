import Foundation
import DMeshCore

public struct DeliveryLogEntry: Codable, Identifiable, Sendable {
    public let id: UUID
    public let messageId: String
    public let sourceNode: String
    public let destinationNode: String
    public let event: DMeshDeliveryStatus
    public let hopCount: Int
    public let timestamp: Date
    public let details: String?
    
    public init(
        id: UUID = UUID(),
        messageId: String,
        sourceNode: String,
        destinationNode: String,
        event: DMeshDeliveryStatus,
        hopCount: Int,
        timestamp: Date = Date(),
        details: String? = nil
    ) {
        self.id = id
        self.messageId = messageId
        self.sourceNode = sourceNode
        self.destinationNode = destinationNode
        self.event = event
        self.hopCount = hopCount
        self.timestamp = timestamp
        self.details = details
    }
}

public final class DeliveryLog: @unchecked Sendable {
    private let storageURL: URL
    private let lock = NSLock()
    private var entries: [DeliveryLogEntry] = []
    
    public init(storageDirectory: URL? = nil) {
        if let dir = storageDirectory {
            self.storageURL = dir.appendingPathComponent("dmesh_delivery_log.json")
        } else {
            let paths = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            let documentsDirectory = paths.first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.storageURL = documentsDirectory.appendingPathComponent("dmesh_delivery_log.json")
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
            self.entries = try decoder.decode([DeliveryLogEntry].self, from: data)
        } catch {
            DMeshLogger.shared.error("Failed to load delivery log: \(error.localizedDescription)")
        }
    }
    
    private func saveToDisk() {
        lock.lock()
        defer { lock.unlock() }
        
        do {
            let parentDir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            encoder.dateEncodingStrategy = .millisecondsSince1970
            let data = try encoder.encode(entries)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            DMeshLogger.shared.error("Failed to persist delivery log: \(error.localizedDescription)")
        }
    }
    
    public func record(
        messageId: String,
        sourceNode: String,
        destinationNode: String,
        event: DMeshDeliveryStatus,
        hopCount: Int,
        details: String? = nil
    ) {
        let entry = DeliveryLogEntry(
            messageId: messageId,
            sourceNode: sourceNode,
            destinationNode: destinationNode,
            event: event,
            hopCount: hopCount,
            details: details
        )
        lock.lock()
        entries.append(entry)
        lock.unlock()
        saveToDisk()
        
        DMeshLogger.shared.log(tag: "DELIVERY_LOG", message: "[\(event.rawValue)] Msg: \(messageId) | Hops: \(hopCount) | Details: \(details ?? "None")")
    }
    
    public func allEntries() -> [DeliveryLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
    
    public func entries(for messageId: String) -> [DeliveryLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries.filter { $0.messageId == messageId }
    }
}

import Foundation
import DMeshCore

public final class NodeStore: @unchecked Sendable {
    private let storageURL: URL
    private let lock = NSLock()
    private var nodes: [String: DMeshNode] = [:]
    
    public init(storageDirectory: URL? = nil) {
        if let dir = storageDirectory {
            self.storageURL = dir.appendingPathComponent("dmesh_nodes.json")
        } else {
            let paths = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            let documentsDirectory = paths.first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.storageURL = documentsDirectory.appendingPathComponent("dmesh_nodes.json")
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
            self.nodes = try decoder.decode([String: DMeshNode].self, from: data)
        } catch {
            DMeshLogger.shared.error("Failed to load node store: \(error.localizedDescription)")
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
            let data = try encoder.encode(nodes)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            DMeshLogger.shared.error("Failed to persist node store: \(error.localizedDescription)")
        }
    }
    
    public func upsert(node: DMeshNode) {
        lock.lock()
        nodes[node.id] = node
        lock.unlock()
        saveToDisk()
    }
    
    public func getNode(id: String) -> DMeshNode? {
        lock.lock()
        defer { lock.unlock() }
        return nodes[id]
    }
    
    public func allNodes() -> [DMeshNode] {
        lock.lock()
        defer { lock.unlock() }
        return Array(nodes.values).sorted(by: { $0.lastSeen > $1.lastSeen })
    }
}

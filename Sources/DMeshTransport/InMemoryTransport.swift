import Foundation
import DMeshCore

/// Simulated network switch/router that manages virtual point-to-point links
/// between `InMemoryTransport` instances in test and CLI simulation environments.
public final class InMemoryNetworkRegistry: @unchecked Sendable {
    public static let shared = InMemoryNetworkRegistry()
    
    private let lock = NSLock()
    private var transports: [String: InMemoryTransport] = [:]
    private var allowedLinks: Set<String> = [] // Bidirectional link keys "NODE-1<->NODE-2"
    
    /// Event callbacks for test assertions and CLI visualization
    public var onPacketTransferred: ((_ sender: String, _ recipient: String, _ data: Data) -> Void)?
    public var onLinkStateChanged: ((_ nodeA: String, _ nodeB: String, _ isConnected: Bool) -> Void)?
    
    public init() {}
    
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        transports.removeAll()
        allowedLinks.removeAll()
        onPacketTransferred = nil
        onLinkStateChanged = nil
    }
    
    public func register(transport: InMemoryTransport) {
        lock.lock()
        defer { lock.unlock() }
        transports[transport.localNode.id] = transport
    }
    
    public func unregister(nodeId: String) {
        lock.lock()
        defer { lock.unlock() }
        transports.removeValue(forKey: nodeId)
    }
    
    public func addLink(between nodeA: String, and nodeB: String) {
        lock.lock()
        let key = linkKey(nodeA, nodeB)
        allowedLinks.insert(key)
        let transportA = transports[nodeA]
        let transportB = transports[nodeB]
        lock.unlock()
        
        onLinkStateChanged?(nodeA, nodeB, true)
        
        // Notify both endpoints if they are currently online
        if let tA = transportA, let tB = transportB {
            if tA.isRunning {
                tA.simulatePeerConnected(tB.localNode)
            }
            if tB.isRunning {
                tB.simulatePeerConnected(tA.localNode)
            }
        }
    }
    
    public func removeLink(between nodeA: String, and nodeB: String) {
        lock.lock()
        let key = linkKey(nodeA, nodeB)
        allowedLinks.remove(key)
        let transportA = transports[nodeA]
        let transportB = transports[nodeB]
        lock.unlock()
        
        onLinkStateChanged?(nodeA, nodeB, false)
        
        if let tA = transportA, let tB = transportB {
            tA.simulatePeerDisconnected(tB.localNode)
            tB.simulatePeerDisconnected(tA.localNode)
        }
    }
    
    public func isLinked(from sender: String, to recipient: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return allowedLinks.contains(linkKey(sender, recipient))
    }
    
    public func send(data: Data, from sender: DMeshNode, to recipient: DMeshNode) throws {
        lock.lock()
        guard allowedLinks.contains(linkKey(sender.id, recipient.id)) else {
            lock.unlock()
            throw NSError(domain: "InMemoryTransport", code: 403, userInfo: [NSLocalizedDescriptionKey: "Simulated link \(sender.id) <-> \(recipient.id) does not exist"])
        }
        guard let destTransport = transports[recipient.id], destTransport.isRunning else {
            lock.unlock()
            throw NSError(domain: "InMemoryTransport", code: 404, userInfo: [NSLocalizedDescriptionKey: "Simulated node \(recipient.id) is offline or unregistered"])
        }
        let callback = onPacketTransferred
        lock.unlock()
        
        callback?(sender.id, recipient.id, data)
        destTransport.receiveSimulatedData(data, from: sender)
    }
    
    public func broadcast(data: Data, from sender: DMeshNode) throws {
        lock.lock()
        var eligibleTransports: [InMemoryTransport] = []
        for (targetId, targetTransport) in transports where targetId != sender.id && targetTransport.isRunning {
            if allowedLinks.contains(linkKey(sender.id, targetId)) {
                eligibleTransports.append(targetTransport)
            }
        }
        let callback = onPacketTransferred
        lock.unlock()
        
        for dest in eligibleTransports {
            callback?(sender.id, dest.localNode.id, data)
            dest.receiveSimulatedData(data, from: sender)
        }
    }
    
    /// Synchronizes connections for a freshly started transport with existing links
    internal func syncActiveLinks(for transport: InMemoryTransport) {
        lock.lock()
        let myId = transport.localNode.id
        var peersToConnect: [DMeshNode] = []
        for (otherId, otherTransport) in transports where otherId != myId && otherTransport.isRunning {
            if allowedLinks.contains(linkKey(myId, otherId)) {
                peersToConnect.append(otherTransport.localNode)
            }
        }
        lock.unlock()
        
        for peer in peersToConnect {
            transport.simulatePeerConnected(peer)
            if let otherTransport = transports[peer.id] {
                otherTransport.simulatePeerConnected(transport.localNode)
            }
        }
    }
    
    private func linkKey(_ a: String, _ b: String) -> String {
        return a < b ? "\(a)<->\(b)" : "\(b)<->\(a)"
    }
}

/// In-memory implementation of `TransportProtocol` for simulation and integration testing.
public final class InMemoryTransport: TransportProtocol, @unchecked Sendable {
    public weak var delegate: TransportDelegate?
    public let localNode: DMeshNode
    public let network: InMemoryNetworkRegistry
    
    private let lock = NSLock()
    private var peers: [String: DMeshNode] = [:]
    public private(set) var isRunning: Bool = false
    
    public var connectedPeers: [DMeshNode] {
        lock.lock()
        defer { lock.unlock() }
        return Array(peers.values)
    }
    
    public init(localNode: DMeshNode, network: InMemoryNetworkRegistry = .shared) {
        self.localNode = localNode
        self.network = network
        network.register(transport: self)
    }
    
    deinit {
        network.unregister(nodeId: localNode.id)
    }
    
    public func start() throws {
        lock.lock()
        isRunning = true
        lock.unlock()
        network.syncActiveLinks(for: self)
    }
    
    public func stop() {
        lock.lock()
        isRunning = false
        let oldPeers = Array(peers.values)
        peers.removeAll()
        lock.unlock()
        
        for peer in oldPeers {
            delegate?.transport(self, didChangeState: .disconnected, forNode: peer)
            delegate?.transport(self, didLoseNode: peer)
        }
    }
    
    public func send(data: Data, to recipient: DMeshNode) throws {
        guard isRunning else {
            throw NSError(domain: "InMemoryTransport", code: 503, userInfo: [NSLocalizedDescriptionKey: "Transport is offline"])
        }
        try network.send(data: data, from: localNode, to: recipient)
    }
    
    public func broadcast(data: Data) throws {
        guard isRunning else {
            throw NSError(domain: "InMemoryTransport", code: 503, userInfo: [NSLocalizedDescriptionKey: "Transport is offline"])
        }
        try network.broadcast(data: data, from: localNode)
    }
    
    // MARK: - Simulation Events Triggered by Network
    
    internal func receiveSimulatedData(_ data: Data, from sender: DMeshNode) {
        delegate?.transport(self, didReceiveData: data, fromNode: sender)
    }
    
    internal func simulatePeerConnected(_ peer: DMeshNode) {
        lock.lock()
        var updated = peer
        updated.connectionState = .connected
        peers[peer.id] = updated
        lock.unlock()
        
        delegate?.transport(self, didDiscoverNode: updated)
        delegate?.transport(self, didChangeState: .connected, forNode: updated)
    }
    
    internal func simulatePeerDisconnected(_ peer: DMeshNode) {
        lock.lock()
        var updated = peer
        updated.connectionState = .disconnected
        peers.removeValue(forKey: peer.id)
        lock.unlock()
        
        delegate?.transport(self, didChangeState: .disconnected, forNode: updated)
        delegate?.transport(self, didLoseNode: updated)
    }
}

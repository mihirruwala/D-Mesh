import Foundation
import DMeshCore

public final class MockTransport: TransportProtocol, @unchecked Sendable {
    public weak var delegate: TransportDelegate?
    public let localNode: DMeshNode
    public var connectedPeers: [DMeshNode] = []
    
    public var sentPackets: [(data: Data, recipient: DMeshNode)] = []
    public var broadcastPackets: [Data] = []
    public var isRunning = false
    
    public var onSend: ((Data, DMeshNode) -> Void)?
    public var onBroadcast: ((Data) -> Void)?
    
    public init(localNode: DMeshNode) {
        self.localNode = localNode
    }
    
    public func start() throws {
        isRunning = true
    }
    
    public func stop() {
        isRunning = false
    }
    
    public func send(data: Data, to recipient: DMeshNode) throws {
        sentPackets.append((data: data, recipient: recipient))
        onSend?(data, recipient)
    }
    
    public func broadcast(data: Data) throws {
        broadcastPackets.append(data)
        onBroadcast?(data)
    }
    
    public func simulateReceive(data: Data, from peer: DMeshNode) {
        delegate?.transport(self, didReceiveData: data, fromNode: peer)
    }
    
    public func simulatePeerConnection(peer: DMeshNode) {
        var p = peer
        p.connectionState = .connected
        if !connectedPeers.contains(where: { $0.id == peer.id }) {
            connectedPeers.append(p)
        }
        delegate?.transport(self, didDiscoverNode: p)
        delegate?.transport(self, didChangeState: .connected, forNode: p)
    }
    
    public func simulatePeerDisconnection(peer: DMeshNode) {
        connectedPeers.removeAll(where: { $0.id == peer.id })
        var p = peer
        p.connectionState = .disconnected
        delegate?.transport(self, didChangeState: .disconnected, forNode: p)
        delegate?.transport(self, didLoseNode: p)
    }
}

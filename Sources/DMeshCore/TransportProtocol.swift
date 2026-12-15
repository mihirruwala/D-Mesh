import Foundation

public protocol TransportDelegate: AnyObject {
    func transport(_ transport: TransportProtocol, didDiscoverNode node: DMeshNode)
    func transport(_ transport: TransportProtocol, didLoseNode node: DMeshNode)
    func transport(_ transport: TransportProtocol, didChangeState state: DMeshConnectionState, forNode node: DMeshNode)
    func transport(_ transport: TransportProtocol, didReceiveData data: Data, fromNode node: DMeshNode)
}

public protocol TransportProtocol: AnyObject {
    var delegate: TransportDelegate? { get set }
    var localNode: DMeshNode { get }
    var connectedPeers: [DMeshNode] { get }
    
    func start() throws
    func stop()
    func send(data: Data, to recipient: DMeshNode) throws
    func broadcast(data: Data) throws
}

import Foundation
import MultipeerConnectivity
import DMeshCore

public final class MultipeerTransport: NSObject, TransportProtocol, @unchecked Sendable {
    public static let serviceType = "dmesh-p2p"
    
    public weak var delegate: TransportDelegate?
    public let localNode: DMeshNode
    
    private let peerID: MCPeerID
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser!
    private var browser: MCNearbyServiceBrowser!
    
    private let lock = NSLock()
    private var peersMap: [MCPeerID: DMeshNode] = [:]
    private var isRunning = false
    
    /// Returns the live connected peers grounded directly in the underlying MCSession
    public var connectedPeers: [DMeshNode] {
        lock.lock()
        defer { lock.unlock() }
        guard let session = session else { return [] }
        return session.connectedPeers.map { pID in
            if let existing = peersMap[pID] {
                var node = existing
                node.connectionState = .connected
                return node
            }
            return DMeshNode(
                id: pID.displayName,
                displayName: pID.displayName,
                nodeType: pID.displayName.contains("RESCUE") ? .rescueStation : .survivor,
                connectionState: .connected,
                lastSeen: Date(),
                transportType: "AWDL_P2P"
            )
        }
    }
    
    public init(localNode: DMeshNode) {
        self.localNode = localNode
        self.peerID = Self.loadOrCreatePeerID(for: localNode.id)
        super.init()
        
        setupSession()
    }
    
    /// Persists MCPeerID in UserDefaults to maintain consistent internal UUID across app launches / CLI runs
    private static func loadOrCreatePeerID(for displayName: String) -> MCPeerID {
        let key = "dmesh.mcpeerid.\(displayName)"
        if let data = UserDefaults.standard.data(forKey: key),
           let unarchived = try? NSKeyedUnarchiver.unarchivedObject(ofClass: MCPeerID.self, from: data) {
            return unarchived
        }
        let newPeerID = MCPeerID(displayName: displayName)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: newPeerID, requiringSecureCoding: true) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return newPeerID
    }
    
    private func setupSession() {
        // Use .none because D-MESH performs application-layer encryption and authentication (DMeshSecurity).
        // .required without a security identity fails TLS negotiation between macOS CLI and iOS,
        // causing MCSession to abort from .connecting to .notConnected.
        self.session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .none)
        self.session.delegate = self
        
        let discoveryInfo: [String: String] = [
            "nodeId": localNode.id,
            "nodeType": localNode.nodeType.rawValue,
            "displayName": localNode.displayName
        ]
        
        self.advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: discoveryInfo,
            serviceType: Self.serviceType
        )
        self.advertiser.delegate = self
        
        self.browser = MCNearbyServiceBrowser(
            peer: peerID,
            serviceType: Self.serviceType
        )
        self.browser.delegate = self
    }
    
    public func start() throws {
        lock.lock()
        guard !isRunning else {
            lock.unlock()
            DMeshLogger.shared.connection("[TRANSPORT_START_SKIP] MultipeerTransport already active for \(localNode.id)")
            return
        }
        isRunning = true
        lock.unlock()
        
        DMeshLogger.shared.connection("[TRANSPORT_START] Starting MultipeerTransport for \(localNode.id) (\(localNode.nodeType.rawValue)) | Service: '\(Self.serviceType)' | PeerID: '\(peerID.displayName)'")
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
    }
    
    public func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            DMeshLogger.shared.connection("[TRANSPORT_STOP_SKIP] MultipeerTransport already stopped for \(localNode.id)")
            return
        }
        isRunning = false
        lock.unlock()
        
        let priorConnectedCount = session?.connectedPeers.count ?? 0
        DMeshLogger.shared.connection("[TRANSPORT_STOP] Stopping MultipeerTransport for \(localNode.id) | Disconnecting MCSession (connected peers was: \(priorConnectedCount))")
        advertiser.stopAdvertisingPeer()
        browser.stopBrowsingForPeers()
        session.disconnect()
        
        lock.lock()
        peersMap.removeAll()
        lock.unlock()
    }
    
    public func send(data: Data, to recipient: DMeshNode) throws {
        lock.lock()
        guard let peerID = peersMap.first(where: { $0.value.id == recipient.id })?.key ?? session.connectedPeers.first(where: { $0.displayName == recipient.id }) else {
            lock.unlock()
            throw NSError(domain: "DMeshTransport", code: 404, userInfo: [NSLocalizedDescriptionKey: "Peer \(recipient.id) not found in connected MCSession"])
        }
        lock.unlock()
        
        try session.send(data, toPeers: [peerID], with: .reliable)
        DMeshLogger.shared.send("Direct frame (\(data.count) bytes) dispatched to \(recipient.id) via MCSession")
    }
    
    public func broadcast(data: Data) throws {
        let connectedIDs = session.connectedPeers
        guard !connectedIDs.isEmpty else {
            DMeshLogger.shared.connection("[BROADCAST_SKIP] Broadcast skipped: session.connectedPeers is empty")
            return
        }
        
        try session.send(data, toPeers: connectedIDs, with: .reliable)
        DMeshLogger.shared.send("Broadcast frame (\(data.count) bytes) dispatched to \(connectedIDs.count) connected peers via MCSession")
    }
    
    private func node(for peerID: MCPeerID, info: [String: String]? = nil) -> DMeshNode {
        lock.lock()
        defer { lock.unlock() }
        if var existing = peersMap[peerID] {
            existing.lastSeen = Date()
            peersMap[peerID] = existing
            return existing
        }
        
        let nodeId = info?["nodeId"] ?? peerID.displayName
        let typeStr = info?["nodeType"] ?? (nodeId.contains("RESCUE") ? DMeshNodeType.rescueStation.rawValue : DMeshNodeType.survivor.rawValue)
        let nodeType = DMeshNodeType(rawValue: typeStr) ?? .survivor
        let displayName = info?["displayName"] ?? peerID.displayName
        
        let newNode = DMeshNode(
            id: nodeId,
            displayName: displayName,
            nodeType: nodeType,
            connectionState: .disconnected,
            lastSeen: Date(),
            transportType: "AWDL_P2P"
        )
        peersMap[peerID] = newNode
        return newNode
    }
}

// MARK: - MCSessionDelegate
extension MultipeerTransport: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        var updatedNode = node(for: peerID)
        
        let stateDescription: String
        let dmeshState: DMeshConnectionState
        switch state {
        case .connected:
            stateDescription = "CONNECTED"
            dmeshState = .connected
        case .connecting:
            stateDescription = "CONNECTING"
            dmeshState = .connecting
        case .notConnected:
            stateDescription = "NOT_CONNECTED (DISCONNECTED)"
            dmeshState = .disconnected
        @unknown default:
            stateDescription = "UNKNOWN(\(state.rawValue))"
            dmeshState = .disconnected
        }
        
        updatedNode.connectionState = dmeshState
        updatedNode.lastSeen = Date()
        
        lock.lock()
        peersMap[peerID] = updatedNode
        lock.unlock()
        
        let currentConnectedCount = session.connectedPeers.count
        let currentConnectedNames = session.connectedPeers.map(\.displayName).joined(separator: ", ")
        DMeshLogger.shared.connection("[SESSION_STATE] Peer \(updatedNode.id) -> \(stateDescription) | session.connectedPeers count: \(currentConnectedCount) [\(currentConnectedNames)]")
        
        delegate?.transport(self, didChangeState: dmeshState, forNode: updatedNode)
    }
    
    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        let sourceNode = node(for: peerID)
        DMeshLogger.shared.receive("Received \(data.count) bytes from physical peer \(sourceNode.id) via MCSession")
        delegate?.transport(self, didReceiveData: data, fromNode: sourceNode)
    }
    
    public func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {
        // Reserved for future streaming (audio/sensor streams)
    }
    
    public func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
    }
    
    public func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        if let error = error {
            DMeshLogger.shared.error("[RESOURCE_ERROR] Finished receiving resource \(resourceName) from \(peerID.displayName) with error: \(error.localizedDescription)")
        }
    }
}

// MARK: - MCNearbyServiceAdvertiserDelegate
extension MultipeerTransport: MCNearbyServiceAdvertiserDelegate {
    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let incomingNode = node(for: peerID)
        let isAlreadyConnected = session.connectedPeers.contains(peerID)
        let contextBytes = context?.count ?? 0
        
        DMeshLogger.shared.connection("[INVITE_RECEIVE] Received invitation from peer '\(incomingNode.id)' (\(incomingNode.nodeType.rawValue)) | contextBytes: \(contextBytes) | alreadyConnected: \(isAlreadyConnected) | current connectedPeers: \(session.connectedPeers.count)")
        
        // Always accept invitations to form ad-hoc mesh cluster
        DMeshLogger.shared.connection("[INVITE_ACCEPT] Auto-accepting invitation from '\(incomingNode.id)' into MCSession")
        invitationHandler(true, self.session)
    }
    
    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DMeshLogger.shared.error("[ADVERTISER_ERROR] Failed to start advertising peer: \(error.localizedDescription) (code: \((error as NSError).code))")
    }
}

// MARK: - MCNearbyServiceBrowserDelegate
extension MultipeerTransport: MCNearbyServiceBrowserDelegate {
    public func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let discoveredNode = node(for: peerID, info: info)
        let sessionCount = session.connectedPeers.count
        DMeshLogger.shared.discovery("[DISCOVERY] Discovered peer: \(discoveredNode.id) [\(discoveredNode.nodeType.rawValue)] via browser (current session.connectedPeers: \(sessionCount))")
        delegate?.transport(self, didDiscoverNode: discoveredNode)
        
        // Prevent duplicate/competing invitations if already connected or currently connecting
        if session.connectedPeers.contains(peerID) {
            DMeshLogger.shared.connection("[INVITE_SKIP] Peer \(discoveredNode.id) is already connected in MCSession; skipping redundant invite")
            return
        }
        
        lock.lock()
        let isAlreadyConnecting = (peersMap[peerID]?.connectionState == .connecting)
        lock.unlock()
        
        if isAlreadyConnecting {
            DMeshLogger.shared.connection("[INVITE_SKIP] Peer \(discoveredNode.id) is currently in CONNECTING state; skipping duplicate invite")
            return
        }
        
        // Asymmetric invitation: Break tie using lexical ordering of Peer IDs to avoid dual-invitation collision
        if peerID.displayName > self.peerID.displayName {
            DMeshLogger.shared.connection("[INVITE_SEND] Inviting discovered peer \(discoveredNode.id) to MCSession (timeout: 15s) [local: '\(self.peerID.displayName)' < remote: '\(peerID.displayName)']")
            browser.invitePeer(peerID, to: self.session, withContext: nil, timeout: 15)
        } else {
            DMeshLogger.shared.connection("[INVITE_WAIT] Awaiting incoming invitation from \(discoveredNode.id) [local: '\(self.peerID.displayName)' >= remote: '\(peerID.displayName)']")
        }
    }
    
    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let lostNode = node(for: peerID)
        DMeshLogger.shared.discovery("[DISCOVERY] Browser lost discovery beacon for peer: \(lostNode.id)")
        
        lock.lock()
        let isConnectedInSession = session?.connectedPeers.contains(peerID) ?? false
        let isConnecting = peersMap[peerID]?.connectionState == .connecting
        lock.unlock()
        
        // Do NOT destroy active or connecting session connections when the browser temporarily drops a beacon
        if isConnectedInSession {
            DMeshLogger.shared.connection("[TRANSPORT] Peer \(lostNode.id) lost in browser discovery beacon, but is actively CONNECTED in MCSession (session count: \(session?.connectedPeers.count ?? 0))")
            return
        }
        
        if isConnecting {
            DMeshLogger.shared.connection("[TRANSPORT] Peer \(lostNode.id) lost in browser discovery beacon while CONNECTING in MCSession; keeping connection in progress")
            return
        }
        
        lock.lock()
        peersMap.removeValue(forKey: peerID)
        lock.unlock()
        
        delegate?.transport(self, didLoseNode: lostNode)
    }
    
    public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DMeshLogger.shared.error("[BROWSER_ERROR] Failed to start browsing for peers: \(error.localizedDescription) (code: \((error as NSError).code))")
    }
}

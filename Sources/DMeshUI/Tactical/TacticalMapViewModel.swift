import Foundation
import SwiftUI
import Combine
import simd
import DMeshCore
import DMeshMesh

@MainActor
public final class TacticalMapViewModel: ObservableObject {
    @Published public var nodes: [String: TacticalNode] = [:]
    @Published public var links: [TacticalLink] = []
    @Published public var activeSOS: TacticalSOSEvent?
    @Published public var selectedNode: TacticalNode?
    @Published public var cameraMode: CameraFocusMode = .tacticalOverview
    @Published public var networkStatus: String = "SEARCHING"
    @Published public var isOfflineMapReady: Bool = false
    @Published public var localResolvedLocation: ResolvedLocationInfo?
    @Published public var sosResolvedLocation: ResolvedLocationInfo?
    
    public let sceneEngine: Tactical3DSceneEngine
    public let tileCache = OfflineMapTileCache.shared
    public let locationIntel = LocationIntelligenceService.shared
    public private(set) var projection: GeographicProjection
    
    private var cancellables = Set<AnyCancellable>()
    public private(set) weak var meshViewModel: DMeshViewModel?
    
    public init(meshViewModel: DMeshViewModel) {
        self.meshViewModel = meshViewModel
        self.sceneEngine = Tactical3DSceneEngine()
        
        // Initial reference origin: use local GPS if available, else standard disaster sector
        let initialOrigin = meshViewModel.locationService.lastKnownLocation ?? DMeshLocation(
            latitude: 12.974937,
            longitude: 79.165795,
            accuracy: 5.0,
            timestamp: Date()
        )
        self.projection = GeographicProjection(origin: initialOrigin, metersPerUnit: 1.0)
        
        setupBindings()
        loadInitialTelemetry()
        preloadOfflineMap(for: initialOrigin)
    }
    
    // MARK: - Telemetry Bindings
    
    private func setupBindings() {
        guard let dmesh = meshViewModel else { return }
        
        // 1. SceneEngine tap callback
        sceneEngine.onNodeTapped = { [weak self] tappedId in
            Task { @MainActor [weak self] in
                self?.selectNode(id: tappedId)
            }
        }
        
        // 2. Local GPS updates
        dmesh.locationService.onLocationUpdated = { [weak self] loc in
            Task { @MainActor [weak self] in
                self?.handleLocalLocationUpdate(loc)
            }
        }
        
        // 3. Observe changes from DMeshViewModel
        dmesh.$connectedPeers
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshTacticalState()
            }
            .store(in: &cancellables)
        
        dmesh.$messages
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshTacticalState()
            }
            .store(in: &cancellables)
        
        dmesh.$activeRoutes
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshTacticalState()
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Telemetry Refresh
    
    public func loadInitialTelemetry() {
        refreshTacticalState()
    }
    
    public func refreshTacticalState() {
        guard let dmesh = meshViewModel else { return }
        
        // 1. Update Network Status
        if !dmesh.connectedPeers.isEmpty {
            networkStatus = "ONLINE (\(dmesh.connectedPeers.count) PEERS)"
        } else if dmesh.isRunning {
            networkStatus = "SEARCHING (STANDALONE)"
        } else {
            networkStatus = "OFFLINE"
        }
        
        // 2. Render Local Node
        let localLoc = dmesh.lastKnownLocation ?? dmesh.locationService.lastKnownLocation
        let localPos = localLoc.map { projection.project($0) } ?? SIMD3<Float>(0, 0, 0)
        
        let localTacNode = TacticalNode(
            id: dmesh.localNode.id,
            displayName: dmesh.localNode.displayName,
            nodeType: dmesh.localNode.nodeType,
            connectionState: dmesh.localNode.connectionState,
            location: localLoc,
            worldPosition: localPos,
            lastSeen: dmesh.localNode.lastSeen,
            batteryLevel: dmesh.localNode.batteryLevel,
            isLocalNode: true,
            isSOSOrigin: dmesh.localNode.nodeType == .survivor && activeSOS?.sourceNode == dmesh.localNode.id,
            activeRoute: nil
        )
        nodes[dmesh.localNode.id] = localTacNode
        sceneEngine.updateNode(localTacNode, accuracyRadius: localLoc.map { projection.accuracyRadiusInScene(accuracyMeters: $0.accuracy) })
        
        // 3. Render Connected Remote Peers
        var currentLinks: [TacticalLink] = []
        
        for (index, peer) in dmesh.connectedPeers.enumerated() {
            // Determine peer position: if peer has known GPS, project it;
            // otherwise arrange in tactical circular radar formation around local node
            let angle = Float(index) * (2.0 * .pi / Float(max(1, dmesh.connectedPeers.count)))
            let defaultDist: Float = peer.nodeType == .rescueStation ? 50.0 : 35.0
            let defaultPos = SIMD3<Float>(sin(angle) * defaultDist, 0, cos(angle) * defaultDist)
            
            let tacNode = TacticalNode(
                id: peer.id,
                displayName: peer.displayName,
                nodeType: peer.nodeType,
                connectionState: peer.connectionState,
                location: nil,
                worldPosition: defaultPos,
                lastSeen: peer.lastSeen,
                batteryLevel: peer.batteryLevel,
                isLocalNode: false,
                isSOSOrigin: false,
                activeRoute: dmesh.activeRoutes[peer.id]
            )
            nodes[peer.id] = tacNode
            sceneEngine.updateNode(tacNode)
            
            // Link between local node and peer
            let link = TacticalLink(
                sourceNodeId: dmesh.localNode.id,
                targetNodeId: peer.id,
                sourcePosition: localPos,
                targetPosition: defaultPos,
                isActive: true,
                isSOSPath: activeSOS != nil && (activeSOS?.sourceNode == peer.id || activeSOS?.destinationNode == peer.id)
            )
            currentLinks.append(link)
            sceneEngine.updateLink(link)
        }
        
        // 4. Process Incoming / Outgoing SOS Packets
        if let latestSOS = dmesh.emergencyQueue.first {
            let pkt = latestSOS.packet
            let sosLoc = pkt.location ?? localLoc ?? projection.origin
            let sosPos = projection.project(sosLoc)
            
            let event = TacticalSOSEvent(
                messageId: pkt.messageId,
                sourceNode: pkt.sourceNode,
                destinationNode: pkt.destinationNode,
                category: "EMERGENCY DISPATCH",
                details: pkt.payload,
                location: sosLoc,
                scenePosition: sosPos,
                status: latestSOS.status,
                hopCount: pkt.hopCount,
                ttl: pkt.ttl,
                timestamp: pkt.timestamp,
                route: dmesh.activeRoutes[pkt.sourceNode] ?? [pkt.sourceNode, pkt.destinationNode]
            )
            self.activeSOS = event
            
            // Reverse-geocode real SOS GPS coordinates
            locationIntel.resolve(location: sosLoc) { [weak self] resolved in
                Task { @MainActor [weak self] in
                    self?.sosResolvedLocation = resolved
                }
            }
            
            // Update survivor node with real GPS from the SOS packet
            var survivorNode = nodes[pkt.sourceNode] ?? TacticalNode(
                id: pkt.sourceNode,
                displayName: "Distressed Survivor",
                nodeType: .survivor,
                connectionState: .connected
            )
            survivorNode.location = sosLoc
            survivorNode.worldPosition = sosPos
            survivorNode.isSOSOrigin = true
            nodes[pkt.sourceNode] = survivorNode
            
            let accuracyInScene = projection.accuracyRadiusInScene(accuracyMeters: sosLoc.accuracy)
            sceneEngine.updateNode(survivorNode, accuracyRadius: accuracyInScene)
            
            // If we have both survivor and rescue station, establish tactical link
            if let rescueNode = nodes.values.first(where: { $0.nodeType == .rescueStation }) {
                let sosLink = TacticalLink(
                    sourceNodeId: survivorNode.id,
                    targetNodeId: rescueNode.id,
                    sourcePosition: survivorNode.worldPosition,
                    targetPosition: rescueNode.worldPosition,
                    isActive: true,
                    isSOSPath: true
                )
                currentLinks.append(sosLink)
                sceneEngine.updateLink(sosLink)
            }
        } else {
            // No active SOS in queue: clear active SOS and restore idle state
            self.activeSOS = nil
            self.sosResolvedLocation = nil
            if var local = nodes[dmesh.localNode.id] {
                local.isSOSOrigin = false
                nodes[dmesh.localNode.id] = local
                sceneEngine.updateNode(local)
            }
        }
        
        self.links = currentLinks
    }
    
    public func resetActiveSOS() {
        self.activeSOS = nil
        self.sosResolvedLocation = nil
        if let dmesh = meshViewModel, var local = nodes[dmesh.localNode.id] {
            local.isSOSOrigin = false
            nodes[dmesh.localNode.id] = local
            sceneEngine.updateNode(local)
        }
        refreshTacticalState()
    }
    
    // MARK: - GPS & Offline Map Handling
    
    private func handleLocalLocationUpdate(_ loc: DMeshLocation) {
        // Resolve local location intelligence
        locationIntel.resolve(location: loc) { [weak self] resolved in
            Task { @MainActor [weak self] in
                self?.localResolvedLocation = resolved
            }
        }
        
        // If reference origin was default, re-anchor to real GPS
        if abs(projection.origin.latitude - loc.latitude) > 0.05 ||
           abs(projection.origin.longitude - loc.longitude) > 0.05 {
            self.projection = GeographicProjection(origin: loc, metersPerUnit: 1.0)
            preloadOfflineMap(for: loc)
        }
        refreshTacticalState()
    }
    
    public func preloadOfflineMap(for location: DMeshLocation) {
        let tileCoord = tileCache.tileCoordinate(for: location, zoom: 16)
        tileCache.loadTile(for: tileCoord) { [weak self] cgImage in
            guard let self = self else { return }
            self.sceneEngine.updateTerrainTexture(with: cgImage)
            self.isOfflineMapReady = true
        }
    }
    
    // MARK: - Node Selection & Interaction
    
    public func selectNode(id: String) {
        self.selectedNode = nodes[id]
        if let node = self.selectedNode {
            let p = node.worldPosition
            sceneEngine.focusOn(position: .init(p.x, p.y, p.z), distance: 50.0)
        }
    }
    
    public func clearSelection() {
        self.selectedNode = nil
        sceneEngine.resetToOverview()
    }
    
    public func focusOnSOS() {
        if let sos = activeSOS {
            let p = sos.scenePosition
            sceneEngine.focusOn(position: .init(p.x, p.y, p.z), distance: 45.0)
        }
    }
}

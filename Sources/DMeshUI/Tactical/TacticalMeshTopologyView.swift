import SwiftUI
import DMeshCore

/// Clean, minimal, non-map tactical mesh schematic visualization.
/// Renders the real node-to-node topology, hop count, and transmission packet path.
public struct TacticalMeshTopologyView: View {
    public let localNode: DMeshNode
    public let peers: [DMeshNode]
    public let activeRoute: [String]?
    public let activeSOS: TacticalSOSEvent?
    
    public init(
        localNode: DMeshNode,
        peers: [DMeshNode],
        activeRoute: [String]? = nil,
        activeSOS: TacticalSOSEvent? = nil
    ) {
        self.localNode = localNode
        self.peers = peers
        self.activeRoute = activeRoute
        self.activeSOS = activeSOS
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(DMeshTheme.brandBlue)
                    Text("TACTICAL MESH TOPOLOGY")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(DMeshTheme.textPrimary)
                }
                
                Spacer()
                
                if let sos = activeSOS {
                    DMeshPillBadge(
                        text: "\(sos.hopCount) Hops • \(sos.status.rawValue.capitalized)",
                        icon: nil,
                        color: sos.isAcknowledged ? DMeshTheme.green : DMeshTheme.red,
                        backgroundColor: sos.isAcknowledged ? DMeshTheme.greenSoft : DMeshTheme.redSoft
                    )
                }
            }
            
            // Hop Path Flow
            let chain = resolvedHopChain()
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(chain.enumerated()), id: \.offset) { index, item in
                        nodeBadge(item: item)
                        
                        if index < chain.count - 1 {
                            hopConnector(isTransmitting: activeSOS != nil)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            
            // Direct Link Status Summary
            HStack {
                Text("Direct Peers in Radio Range: \(peers.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DMeshTheme.textSecondary)
                
                Spacer()
                
                DMeshPillBadge(
                    text: peers.isEmpty ? "Standalone" : "Links Active",
                    icon: nil,
                    color: peers.isEmpty ? DMeshTheme.orange : DMeshTheme.green,
                    backgroundColor: peers.isEmpty ? DMeshTheme.orangeSoft : DMeshTheme.greenSoft
                )
            }
        }
        .dmeshCard(padding: 16, cornerRadius: 20)
    }
    
    // MARK: - Node Badge
    
    struct ChainItem {
        let id: String
        let role: String
        let isLocal: Bool
        let isSOSOrigin: Bool
        let isDestination: Bool
    }
    
    private func nodeBadge(item: ChainItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle()
                    .fill(item.isSOSOrigin ? DMeshTheme.red : (item.isDestination ? DMeshTheme.green : DMeshTheme.brandBlue))
                    .frame(width: 6, height: 6)
                Text(item.id)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(DMeshTheme.textPrimary)
            }
            
            Text(item.role)
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(item.isLocal ? DMeshTheme.brandBlue : DMeshTheme.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(item.isSOSOrigin ? DMeshTheme.redSoft : (item.isDestination ? DMeshTheme.greenSoft : DMeshTheme.brandBlueSoft))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(item.isSOSOrigin ? DMeshTheme.redBorder : DMeshTheme.borderLight, lineWidth: 1)
        )
    }
    
    // MARK: - Hop Connector
    
    private func hopConnector(isTransmitting: Bool) -> some View {
        HStack(spacing: 3) {
            Rectangle()
                .fill(DMeshTheme.borderLight)
                .frame(width: 12, height: 2)
            
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(isTransmitting ? DMeshTheme.red : DMeshTheme.brandBlue)
            
            Rectangle()
                .fill(DMeshTheme.borderLight)
                .frame(width: 12, height: 2)
        }
    }
    
    // MARK: - Chain Resolution
    
    private func resolvedHopChain() -> [ChainItem] {
        if let sos = activeSOS, !sos.route.isEmpty {
            return sos.route.map { nodeId in
                ChainItem(
                    id: nodeId,
                    role: nodeId == sos.sourceNode ? "Survivor" : (nodeId == sos.destinationNode ? "Rescue" : "Relay"),
                    isLocal: nodeId == localNode.id,
                    isSOSOrigin: nodeId == sos.sourceNode,
                    isDestination: nodeId == sos.destinationNode
                )
            }
        }
        
        var chain: [ChainItem] = []
        chain.append(ChainItem(
            id: localNode.id,
            role: localNode.nodeType.rawValue.capitalized,
            isLocal: true,
            isSOSOrigin: false,
            isDestination: localNode.nodeType == .rescueStation
        ))
        
        for peer in peers {
            chain.append(ChainItem(
                id: peer.id,
                role: peer.nodeType.rawValue.capitalized,
                isLocal: false,
                isSOSOrigin: false,
                isDestination: peer.nodeType == .rescueStation
            ))
        }
        
        return chain
    }
}

import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum MultiProcessNodeRunner {
    public static func run(nodeId: String, role: String) {
        setbuf(stdout, nil)
        let type: DMeshNodeType
        switch role.lowercased() {
        case "survivor": type = .survivor
        case "relay": type = .relay
        case "rescue", "rescuestation", "rescue_station": type = .rescueStation
        default: type = .survivor
        }
        
        let port = LocalSocketTopology.port(for: nodeId) ?? 52001
        
        let localNode = DMeshNode(
            id: nodeId,
            displayName: "Simulation \(nodeId) (\(role.capitalized))",
            nodeType: type,
            connectionState: .connected,
            batteryLevel: 1.0,
            transportType: "LOCAL_UDP"
        )
        
        let transport = LocalSocketTransport(localNode: localNode, port: port)
        
        // Persistent/isolated storage directory per node
        let storageDir = FileManager.default.temporaryDirectory.appendingPathComponent("dmesh_node_\(nodeId)")
        try? FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        
        let meshEngine = MeshEngine(localNode: localNode, transport: transport, storageDirectory: storageDir)
        
        // Callback hooks for actual transport/mesh events
        meshEngine.onPacketReceived = { packet in
            if packet.messageType == .sos {
                if packet.destinationNode == localNode.id {
                    print("\n[DELIVERED] Packet reached \(localNode.id)")
                    print("Packet ID : \(packet.messageId)")
                    print("From      : \(packet.sourceNode)")
                    print("Hops      : \(packet.hopCount)")
                    print("TTL       : \(packet.ttl)")
                    print("Payload   : \(packet.payload)")
                    print("[ACK] \(localNode.id) → NODE-B (dispatching return ACK)\n")
                } else {
                    print("\n[RECEIVE] Packet \(packet.messageId) from \(packet.sourceNode)")
                }
            } else if packet.messageType == .ack {
                if packet.destinationNode == localNode.id {
                    let originalId = packet.payload.replacingOccurrences(of: "ACK:", with: "")
                    print("\n[ACK] Delivery confirmed for SOS \(originalId) from \(packet.sourceNode)")
                    print("End-to-end delivery confirmed (Hops: \(packet.hopCount))\n")
                } else {
                    print("\n[ACK] Forwarding ACK \(packet.messageId) toward \(packet.destinationNode)\n")
                }
            }
        }
        
        meshEngine.onDeliveryStatusChanged = { messageId, status in
            if status == .delivered {
                print("📦 Message [\(messageId)] -> DELIVERED")
            }
        }
        
        do {
            try meshEngine.start()
            
            // Seed routing knowledge according to topology:
            if nodeId == "NODE-A" {
                // Node A knows Node B is direct neighbor and routes to RESCUE via B
                let routeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay, connectionState: .connected, transportType: "LOCAL_UDP")
                meshEngine.routingEngine.updateDirectNeighbor(routeB, isConnected: true)
                let ad = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
                meshEngine.routingEngine.processRouteAdvertisement(ad, fromNeighbor: routeB)
            } else if nodeId == "NODE-B" {
                // Node B knows both Node A and Node RESCUE are direct neighbors
                let routeA = DMeshNode(id: "NODE-A", displayName: "Survivor A", nodeType: .survivor, connectionState: .connected, transportType: "LOCAL_UDP")
                let routeRescue = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue Station", nodeType: .rescueStation, connectionState: .connected, transportType: "LOCAL_UDP")
                meshEngine.routingEngine.updateDirectNeighbor(routeA, isConnected: true)
                meshEngine.routingEngine.updateDirectNeighbor(routeRescue, isConnected: true)
            } else if nodeId == "NODE-RESCUE" {
                // Node RESCUE knows Node B is direct neighbor and routes to A via B
                let routeB = DMeshNode(id: "NODE-B", displayName: "Relay B", nodeType: .relay, connectionState: .connected, transportType: "LOCAL_UDP")
                meshEngine.routingEngine.updateDirectNeighbor(routeB, isConnected: true)
                let ad = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)])
                meshEngine.routingEngine.processRouteAdvertisement(ad, fromNeighbor: routeB)
            }
            
            let neighbors = LocalSocketTopology.allowedNeighbors[nodeId] ?? []
            
            print("""
===============================================================
D-MESH SIMULATION NODE
Node ID:   \(nodeId)
Type:      \(type.rawValue)
Transport: LOCAL_UDP
Port:      \(port)

Connected simulation peers:
\(neighbors.map { "- " + $0 }.joined(separator: "\n"))
===============================================================
""")
            if nodeId == "NODE-A" {
                print("Interactive Commands:")
                print("  sos <DESTINATION> <MESSAGE>")
                print("  Example: sos NODE-RESCUE Trapped on roof\n")
            }
            print("Press Ctrl+C to stop.\n")
            
            // Interactive CLI stdin loop on background thread for interactive nodes
            DispatchQueue.global(qos: .userInitiated).async {
                while let line = readLine() {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    
                    let parts = trimmed.components(separatedBy: " ")
                    if parts[0].lowercased() == "sos" {
                        let dest = parts.count > 1 ? parts[1] : "NODE-RESCUE"
                        let payload = parts.count > 2 ? parts.dropFirst(2).joined(separator: " ") : "Emergency assistance requested"
                        
                        print("\n[SEND] \(nodeId) → \(dest)")
                        print("Payload: \(payload)")
                        do {
                            let packet = try meshEngine.send(
                                payload: payload,
                                destination: dest,
                                messageType: .sos,
                                priority: .critical
                            )
                            print("Packet ID: \(packet.messageId)")
                            print("Dispatched to local next hop toward \(dest)\n")
                        } catch {
                            print("❌ Error sending SOS: \(error.localizedDescription)\n")
                        }
                    } else if parts[0].lowercased() == "ping" {
                        let dest = parts.count > 1 ? parts[1] : "NODE-RESCUE"
                        do {
                            let packet = try meshEngine.send(
                                payload: "PING from \(nodeId)",
                                destination: dest,
                                messageType: .message,
                                priority: .routine
                            )
                            print("Dispatched ping [\(packet.messageId)] to \(dest)")
                        } catch {
                            print("❌ Error sending ping: \(error.localizedDescription)")
                        }
                    } else if parts[0].lowercased() == "routes" {
                        print("Known Routes: \(meshEngine.routingEngine.allKnownRoutes())")
                    } else {
                        print("Unrecognized command. Type 'sos NODE-RESCUE <message>' to send an SOS.")
                    }
                }
            }
            
            RunLoop.main.run()
        } catch {
            print("Fatal: Failed to start node \(nodeId): \(error.localizedDescription)")
            exit(1)
        }
    }
}

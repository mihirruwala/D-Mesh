import Foundation
import DMeshCore
import DMeshTransport
import DMeshMesh
import DMeshPersistence
import DMeshSecurity

print("""
===============================================================
       D-MESH: DISASTER-RESILIENT EMERGENCY NETWORK
           Real-Device Verification Harness & CLI
===============================================================
""")

let arguments = CommandLine.arguments
let mode = arguments.count > 1 ? arguments[1].lowercased() : "rescue"

if mode == "simulate-multihop" {
    let result = MultiHopSimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "simulate-3hop" || mode == "simulate-threehop" {
    let result = ThreeHopSimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "simulate-ttl" {
    let result = TTLSimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "simulate-duplicate" || mode == "simulate-dup" {
    let result = DuplicateSimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "simulate-link-failure" || mode == "simulate-failure" {
    let result = LinkFailureSimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "simulate-route-recovery" || mode == "simulate-recovery" {
    let result = RouteRecoverySimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "simulate-store-forward" || mode == "simulate-store-and-forward" {
    let result = StoreAndForwardSimulationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "evaluate-performance" || mode == "perf" {
    let result = PerformanceEvaluationRunner.run(silent: false)
    exit(result.isSuccess ? 0 : 1)
}

if mode == "node" {
    let nodeId = arguments.count > 2 ? arguments[2].uppercased() : "NODE-A"
    let role = arguments.count > 3 ? arguments[3].lowercased() : "survivor"
    MultiProcessNodeRunner.run(nodeId: nodeId, role: role)
    exit(0)
}

let nodeId = mode == "rescue" ? "NODE-RESCUE" : (arguments.count > 2 ? arguments[2] : "NODE-MACBOOK")
let nodeType: DMeshNodeType = mode == "rescue" ? .rescueStation : .relay

let localNode = DMeshNode(
    id: nodeId,
    displayName: "Rescue BaseStation (MacBook)",
    nodeType: nodeType,
    connectionState: .connected,
    batteryLevel: 1.0,
    transportType: "AWDL_P2P"
)

DMeshLogger.shared.identity("Local node ID: \(localNode.id)")
DMeshLogger.shared.identity("Role: \(localNode.nodeType.rawValue)")

let transport = MultipeerTransport(localNode: localNode)
let meshEngine = MeshEngine(localNode: localNode, transport: transport)

meshEngine.onPacketReceived = { packet in
    print(packet.messageType == .sos ? "\n🚨 [EMERGENCY SOS RECEIVED] 🚨" : "\n📨 [MESSAGE RECEIVED]")
    print("---------------------------------------------------------------")
    print("Message ID   : \(packet.messageId)")
    print("Source Node  : \(packet.sourceNode)")
    print("Destination  : \(packet.destinationNode)")
    print("Type         : \(packet.messageType.rawValue)")
    print("Priority     : \(packet.priority.rawValue)")
    print("Hop Count    : \(packet.hopCount)")
    print("TTL Remaining: \(packet.ttl)")
    print("Timestamp    : \(packet.timestamp)")
    print("Payload      : \(packet.payload)")
    if let loc = packet.location {
        print("GPS Location : Lat \(loc.latitude), Lon \(loc.longitude) (Accuracy: \(loc.accuracy)m)")
    } else {
        print("GPS Location : UNAVAILABLE")
    }
    print("---------------------------------------------------------------\n")
}

meshEngine.onDeliveryStatusChanged = { messageId, status in
    print("📦 Status Update: Message [\(messageId)] -> \(status.rawValue)")
}

meshEngine.onPeersUpdated = { peers in
    print("\n📡 Active Nearby Peers in Range: \(peers.count)")
    for peer in peers {
        print(" - \(peer.id) [\(peer.nodeType.rawValue)] (State: \(peer.connectionState.rawValue), Last Seen: \(peer.lastSeen))")
    }
}

do {
    try meshEngine.start()
    print("Node \(nodeId) running in [\(mode.uppercased())] mode.")
    print("Listening for nearby peers via MultipeerConnectivity (AWDL/BLE)...")
    print("Press Ctrl+C to terminate.")
    
    // Keep process alive
    RunLoop.main.run()
} catch {
    print("Fatal: Failed to start D-MESH engine: \(error.localizedDescription)")
    exit(1)
}

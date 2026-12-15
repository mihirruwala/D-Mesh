import Foundation
import DMeshCore
import DMeshTransport
import DMeshPersistence
import DMeshSecurity

public enum PerformanceEvaluationRunner {
    public struct ScenarioMetrics {
        public let name: String
        public let totalPackets: Int
        public let deliveredPackets: Int
        public let failedPackets: Int
        public let deliveryRate: Double
        public let averageLatencyMs: Double
        public let minLatencyMs: Double
        public let maxLatencyMs: Double
        public let averageAckRttMs: Double
        public let averageHops: Double
        public let averageTtlConsumed: Double
        public let throughputPacketsPerSec: Double
    }
    
    public struct EvaluationResult {
        public let scenario1Hop: ScenarioMetrics
        public let scenario2Hop: ScenarioMetrics
        public let scenario3Hop: ScenarioMetrics
        public let isSuccess: Bool
    }
    
    public static func run(silent: Bool = false, packetCountPerScenario: Int = 100) -> EvaluationResult {
        if !silent {
            print("""
===============================================================
D-MESH PERFORMANCE EVALUATION
===============================================================
Executing deterministic real-measurement trials (\(packetCountPerScenario) packets/scenario)...
""")
        }
        
        let m1 = evaluate1Hop(packetCount: packetCountPerScenario)
        let m2 = evaluate2Hop(packetCount: packetCountPerScenario)
        let m3 = evaluate3Hop(packetCount: packetCountPerScenario)
        
        let isSuccess = (m1.deliveredPackets == m1.totalPackets) &&
                        (m2.deliveredPackets == m2.totalPackets) &&
                        (m3.deliveredPackets == m3.totalPackets)
        
        if !silent {
            print("""
SCENARIO: 1-HOP (A → RESCUE)
Packets: \(m1.totalPackets)
Delivered: \(m1.deliveredPackets)
Delivery Rate: \(String(format: "%.1f", m1.deliveryRate * 100))%
Average Latency: \(String(format: "%.3f", m1.averageLatencyMs)) ms (min: \(String(format: "%.3f", m1.minLatencyMs)) ms, max: \(String(format: "%.3f", m1.maxLatencyMs)) ms)
Average ACK RTT: \(String(format: "%.3f", m1.averageAckRttMs)) ms
Average Hops: \(String(format: "%.2f", m1.averageHops))
Average TTL Consumed: \(String(format: "%.2f", m1.averageTtlConsumed))
Throughput: \(String(format: "%.1f", m1.throughputPacketsPerSec)) pkts/sec

SCENARIO: 2-HOP (A → B → RESCUE)
Packets: \(m2.totalPackets)
Delivered: \(m2.deliveredPackets)
Delivery Rate: \(String(format: "%.1f", m2.deliveryRate * 100))%
Average Latency: \(String(format: "%.3f", m2.averageLatencyMs)) ms (min: \(String(format: "%.3f", m2.minLatencyMs)) ms, max: \(String(format: "%.3f", m2.maxLatencyMs)) ms)
Average ACK RTT: \(String(format: "%.3f", m2.averageAckRttMs)) ms
Average Hops: \(String(format: "%.2f", m2.averageHops))
Average TTL Consumed: \(String(format: "%.2f", m2.averageTtlConsumed))
Throughput: \(String(format: "%.1f", m2.throughputPacketsPerSec)) pkts/sec

SCENARIO: 3-HOP (A → B → C → RESCUE)
Packets: \(m3.totalPackets)
Delivered: \(m3.deliveredPackets)
Delivery Rate: \(String(format: "%.1f", m3.deliveryRate * 100))%
Average Latency: \(String(format: "%.3f", m3.averageLatencyMs)) ms (min: \(String(format: "%.3f", m3.minLatencyMs)) ms, max: \(String(format: "%.3f", m3.maxLatencyMs)) ms)
Average ACK RTT: \(String(format: "%.3f", m3.averageAckRttMs)) ms
Average Hops: \(String(format: "%.2f", m3.averageHops))
Average TTL Consumed: \(String(format: "%.2f", m3.averageTtlConsumed))
Throughput: \(String(format: "%.1f", m3.throughputPacketsPerSec)) pkts/sec

COMPARISON:
1-hop vs 2-hop: +\(String(format: "%.3f", m2.averageLatencyMs - m1.averageLatencyMs)) ms forward latency, +1.0 hops
2-hop vs 3-hop: +\(String(format: "%.3f", m3.averageLatencyMs - m2.averageLatencyMs)) ms forward latency, +1.0 hops

NOTE ON SIMULATION LIMITATIONS:
Measurements reflect actual in-memory dispatch, cryptographic hashing, route lookups, and serialization.
Wall-clock latencies exclude wireless RF propagation/medium contention delays.

RESULT: \(isSuccess ? "PASS" : "FAIL")
===============================================================
""")
        }
        
        return EvaluationResult(
            scenario1Hop: m1,
            scenario2Hop: m2,
            scenario3Hop: m3,
            isSuccess: isSuccess
        )
    }
    
    // MARK: - Scenario A: 1-Hop Direct
    private static func evaluate1Hop(packetCount: Int) -> ScenarioMetrics {
        let registry = InMemoryNetworkRegistry()
        let nodeA = DMeshNode(id: "NODE-A", displayName: "A", nodeType: .survivor)
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue", nodeType: .rescueStation)
        
        let tempA = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempR = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: tempA)
            try? FileManager.default.removeItem(at: tempR)
        }
        
        let tA = InMemoryTransport(localNode: nodeA, network: registry)
        let tR = InMemoryTransport(localNode: nodeR, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: tA, storageDirectory: tempA)
        let engineR = MeshEngine(localNode: nodeR, transport: tR, storageDirectory: tempR)
        
        try! engineA.start()
        try! engineR.start()
        defer {
            engineA.stop()
            engineR.stop()
        }
        
        registry.addLink(between: "NODE-A", and: "NODE-RESCUE")
        engineA.routingEngine.updateDirectNeighbor(nodeR, isConnected: true)
        engineR.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        
        var dispatchTimes: [String: DispatchTime] = [:]
        var deliveryTimes: [String: DispatchTime] = [:]
        var ackTimes: [String: DispatchTime] = [:]
        var hopsRecorded: [Int] = []
        var ttlConsumedRecorded: [Int] = []
        
        let lock = NSLock()
        engineR.onPacketReceived = { pkt in
            let now = DispatchTime.now()
            lock.lock()
            deliveryTimes[pkt.messageId] = now
            hopsRecorded.append(pkt.hopCount)
            ttlConsumedRecorded.append(8 - pkt.ttl)
            lock.unlock()
        }
        
        engineA.onDeliveryStatusChanged = { msgId, status in
            if status == .delivered {
                let now = DispatchTime.now()
                lock.lock()
                ackTimes[msgId] = now
                lock.unlock()
            }
        }
        
        let overallStart = DispatchTime.now()
        for i in 0..<packetCount {
            let start = DispatchTime.now()
            let pkt = try! engineA.send(payload: "1-HOP PERF \(i)", destination: "NODE-RESCUE", messageType: .sos, priority: .critical, ttl: 8)
            lock.lock()
            dispatchTimes[pkt.messageId] = start
            lock.unlock()
        }
        
        Thread.sleep(forTimeInterval: 0.1)
        let overallEnd = DispatchTime.now()
        
        return computeMetrics(
            name: "1-HOP",
            totalCount: packetCount,
            dispatchTimes: dispatchTimes,
            deliveryTimes: deliveryTimes,
            ackTimes: ackTimes,
            hops: hopsRecorded,
            ttlConsumed: ttlConsumedRecorded,
            durationNs: overallEnd.uptimeNanoseconds - overallStart.uptimeNanoseconds
        )
    }
    
    // MARK: - Scenario B: 2-Hop
    private static func evaluate2Hop(packetCount: Int) -> ScenarioMetrics {
        let registry = InMemoryNetworkRegistry()
        let nodeA = DMeshNode(id: "NODE-A", displayName: "A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "B", nodeType: .relay)
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue", nodeType: .rescueStation)
        
        let tempA = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempB = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempR = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: tempA)
            try? FileManager.default.removeItem(at: tempB)
            try? FileManager.default.removeItem(at: tempR)
        }
        
        let tA = InMemoryTransport(localNode: nodeA, network: registry)
        let tB = InMemoryTransport(localNode: nodeB, network: registry)
        let tR = InMemoryTransport(localNode: nodeR, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: tA, storageDirectory: tempA)
        let engineB = MeshEngine(localNode: nodeB, transport: tB, storageDirectory: tempB)
        let engineR = MeshEngine(localNode: nodeR, transport: tR, storageDirectory: tempR)
        
        try! engineA.start()
        try! engineB.start()
        try! engineR.start()
        defer {
            engineA.stop()
            engineB.stop()
            engineR.stop()
        }
        
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-RESCUE")
        
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeR, isConnected: true)
        engineR.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        
        let adBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        let adBtoR = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)])
        engineR.routingEngine.processRouteAdvertisement(adBtoR, fromNeighbor: nodeB)
        
        var dispatchTimes: [String: DispatchTime] = [:]
        var deliveryTimes: [String: DispatchTime] = [:]
        var ackTimes: [String: DispatchTime] = [:]
        var hopsRecorded: [Int] = []
        var ttlConsumedRecorded: [Int] = []
        
        let lock = NSLock()
        engineR.onPacketReceived = { pkt in
            let now = DispatchTime.now()
            lock.lock()
            deliveryTimes[pkt.messageId] = now
            hopsRecorded.append(pkt.hopCount)
            ttlConsumedRecorded.append(8 - pkt.ttl)
            lock.unlock()
        }
        
        engineA.onDeliveryStatusChanged = { msgId, status in
            if status == .delivered {
                let now = DispatchTime.now()
                lock.lock()
                ackTimes[msgId] = now
                lock.unlock()
            }
        }
        
        let overallStart = DispatchTime.now()
        for i in 0..<packetCount {
            let start = DispatchTime.now()
            let pkt = try! engineA.send(payload: "2-HOP PERF \(i)", destination: "NODE-RESCUE", messageType: .sos, priority: .critical, ttl: 8)
            lock.lock()
            dispatchTimes[pkt.messageId] = start
            lock.unlock()
        }
        
        Thread.sleep(forTimeInterval: 0.1)
        let overallEnd = DispatchTime.now()
        
        return computeMetrics(
            name: "2-HOP",
            totalCount: packetCount,
            dispatchTimes: dispatchTimes,
            deliveryTimes: deliveryTimes,
            ackTimes: ackTimes,
            hops: hopsRecorded,
            ttlConsumed: ttlConsumedRecorded,
            durationNs: overallEnd.uptimeNanoseconds - overallStart.uptimeNanoseconds
        )
    }
    
    // MARK: - Scenario C: 3-Hop
    private static func evaluate3Hop(packetCount: Int) -> ScenarioMetrics {
        let registry = InMemoryNetworkRegistry()
        let nodeA = DMeshNode(id: "NODE-A", displayName: "A", nodeType: .survivor)
        let nodeB = DMeshNode(id: "NODE-B", displayName: "B", nodeType: .relay)
        let nodeC = DMeshNode(id: "NODE-C", displayName: "C", nodeType: .relay)
        let nodeR = DMeshNode(id: "NODE-RESCUE", displayName: "Rescue", nodeType: .rescueStation)
        
        let tempA = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempB = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempC = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tempR = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: tempA)
            try? FileManager.default.removeItem(at: tempB)
            try? FileManager.default.removeItem(at: tempC)
            try? FileManager.default.removeItem(at: tempR)
        }
        
        let tA = InMemoryTransport(localNode: nodeA, network: registry)
        let tB = InMemoryTransport(localNode: nodeB, network: registry)
        let tC = InMemoryTransport(localNode: nodeC, network: registry)
        let tR = InMemoryTransport(localNode: nodeR, network: registry)
        
        let engineA = MeshEngine(localNode: nodeA, transport: tA, storageDirectory: tempA)
        let engineB = MeshEngine(localNode: nodeB, transport: tB, storageDirectory: tempB)
        let engineC = MeshEngine(localNode: nodeC, transport: tC, storageDirectory: tempC)
        let engineR = MeshEngine(localNode: nodeR, transport: tR, storageDirectory: tempR)
        
        try! engineA.start()
        try! engineB.start()
        try! engineC.start()
        try! engineR.start()
        defer {
            engineA.stop()
            engineB.stop()
            engineC.stop()
            engineR.stop()
        }
        
        registry.addLink(between: "NODE-A", and: "NODE-B")
        registry.addLink(between: "NODE-B", and: "NODE-C")
        registry.addLink(between: "NODE-C", and: "NODE-RESCUE")
        
        engineA.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeA, isConnected: true)
        engineB.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        engineC.routingEngine.updateDirectNeighbor(nodeB, isConnected: true)
        engineC.routingEngine.updateDirectNeighbor(nodeR, isConnected: true)
        engineR.routingEngine.updateDirectNeighbor(nodeC, isConnected: true)
        
        let adCtoB = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 1)])
        engineB.routingEngine.processRouteAdvertisement(adCtoB, fromNeighbor: nodeC)
        let adBtoA = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-RESCUE", hopCount: 2)])
        engineA.routingEngine.processRouteAdvertisement(adBtoA, fromNeighbor: nodeB)
        
        let adBtoC = DMeshRouteAdvertisement(advertisingNodeId: "NODE-B", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 1)])
        engineC.routingEngine.processRouteAdvertisement(adBtoC, fromNeighbor: nodeB)
        let adCtoR = DMeshRouteAdvertisement(advertisingNodeId: "NODE-C", routes: [DMeshRouteItem(destinationId: "NODE-A", hopCount: 2)])
        engineR.routingEngine.processRouteAdvertisement(adCtoR, fromNeighbor: nodeC)
        
        var dispatchTimes: [String: DispatchTime] = [:]
        var deliveryTimes: [String: DispatchTime] = [:]
        var ackTimes: [String: DispatchTime] = [:]
        var hopsRecorded: [Int] = []
        var ttlConsumedRecorded: [Int] = []
        
        let lock = NSLock()
        engineR.onPacketReceived = { pkt in
            let now = DispatchTime.now()
            lock.lock()
            deliveryTimes[pkt.messageId] = now
            hopsRecorded.append(pkt.hopCount)
            ttlConsumedRecorded.append(8 - pkt.ttl)
            lock.unlock()
        }
        
        engineA.onDeliveryStatusChanged = { msgId, status in
            if status == .delivered {
                let now = DispatchTime.now()
                lock.lock()
                ackTimes[msgId] = now
                lock.unlock()
            }
        }
        
        let overallStart = DispatchTime.now()
        for i in 0..<packetCount {
            let start = DispatchTime.now()
            let pkt = try! engineA.send(payload: "3-HOP PERF \(i)", destination: "NODE-RESCUE", messageType: .sos, priority: .critical, ttl: 8)
            lock.lock()
            dispatchTimes[pkt.messageId] = start
            lock.unlock()
        }
        
        Thread.sleep(forTimeInterval: 0.1)
        let overallEnd = DispatchTime.now()
        
        return computeMetrics(
            name: "3-HOP",
            totalCount: packetCount,
            dispatchTimes: dispatchTimes,
            deliveryTimes: deliveryTimes,
            ackTimes: ackTimes,
            hops: hopsRecorded,
            ttlConsumed: ttlConsumedRecorded,
            durationNs: overallEnd.uptimeNanoseconds - overallStart.uptimeNanoseconds
        )
    }
    
    private static func computeMetrics(
        name: String,
        totalCount: Int,
        dispatchTimes: [String: DispatchTime],
        deliveryTimes: [String: DispatchTime],
        ackTimes: [String: DispatchTime],
        hops: [Int],
        ttlConsumed: [Int],
        durationNs: UInt64
    ) -> ScenarioMetrics {
        var latenciesMs: [Double] = []
        var ackRttsMs: [Double] = []
        
        for (id, startTime) in dispatchTimes {
            if let deliveredTime = deliveryTimes[id] {
                let diffNs = Double(deliveredTime.uptimeNanoseconds - startTime.uptimeNanoseconds)
                latenciesMs.append(diffNs / 1_000_000.0)
            }
            if let ackTime = ackTimes[id] {
                let diffNs = Double(ackTime.uptimeNanoseconds - startTime.uptimeNanoseconds)
                ackRttsMs.append(diffNs / 1_000_000.0)
            }
        }
        
        let delivered = deliveryTimes.count
        let failed = totalCount - delivered
        let deliveryRate = Double(delivered) / Double(totalCount)
        
        let avgLatency = latenciesMs.isEmpty ? 0.0 : latenciesMs.reduce(0, +) / Double(latenciesMs.count)
        let minLatency = latenciesMs.min() ?? 0.0
        let maxLatency = latenciesMs.max() ?? 0.0
        
        let avgAckRtt = ackRttsMs.isEmpty ? 0.0 : ackRttsMs.reduce(0, +) / Double(ackRttsMs.count)
        let avgHops = hops.isEmpty ? 0.0 : Double(hops.reduce(0, +)) / Double(hops.count)
        let avgTtl = ttlConsumed.isEmpty ? 0.0 : Double(ttlConsumed.reduce(0, +)) / Double(ttlConsumed.count)
        
        let durationSec = Double(durationNs) / 1_000_000_000.0
        let throughput = durationSec > 0 ? Double(delivered) / durationSec : 0.0
        
        return ScenarioMetrics(
            name: name,
            totalPackets: totalCount,
            deliveredPackets: delivered,
            failedPackets: failed,
            deliveryRate: deliveryRate,
            averageLatencyMs: avgLatency,
            minLatencyMs: minLatency,
            maxLatencyMs: maxLatency,
            averageAckRttMs: avgAckRtt,
            averageHops: avgHops,
            averageTtlConsumed: avgTtl,
            throughputPacketsPerSec: throughput
        )
    }
}

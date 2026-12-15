import Foundation
import DMeshCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Configuration and topology mapping for multi-process CLI simulation.
public enum LocalSocketTopology {
    public static let defaultPorts: [String: UInt16] = [
        "NODE-A": 52001,
        "NODE-B": 52002,
        "NODE-RESCUE": 52003
    ]
    
    /// Allowed direct point-to-point links. Direct NODE-A <-> NODE-RESCUE is strictly prohibited.
    public static let allowedNeighbors: [String: Set<String>] = [
        "NODE-A": ["NODE-B"],
        "NODE-B": ["NODE-A", "NODE-RESCUE"],
        "NODE-RESCUE": ["NODE-B"]
    ]
    
    public static func port(for nodeId: String) -> UInt16? {
        defaultPorts[nodeId]
    }
    
    public static func nodeId(forPort port: UInt16) -> String? {
        defaultPorts.first(where: { $0.value == port })?.key
    }
    
    public static func isLinkAllowed(from source: String, to destination: String) -> Bool {
        allowedNeighbors[source]?.contains(destination) ?? false
    }
    
    public static func configuredNeighbors(for nodeId: String) -> [DMeshNode] {
        let neighborIds = allowedNeighbors[nodeId] ?? []
        return neighborIds.compactMap { id in
            let type: DMeshNodeType
            switch id {
            case "NODE-RESCUE": type = .rescueStation
            case "NODE-B": type = .relay
            default: type = .survivor
            }
            return DMeshNode(
                id: id,
                displayName: "Simulation \(id)",
                nodeType: type,
                connectionState: .connected,
                batteryLevel: 1.0,
                transportType: "LOCAL_UDP"
            )
        }
    }
}

/// Test-only inter-process transport using POSIX UDP sockets over 127.0.0.1.
/// Allows independent CLI processes in separate terminal windows to run real MeshEngine instances.
public final class LocalSocketTransport: TransportProtocol, @unchecked Sendable {
    public weak var delegate: TransportDelegate?
    public let localNode: DMeshNode
    public let port: UInt16
    
    private let lock = NSLock()
    private var peersMap: [String: DMeshNode] = [:]
    private var socketFd: Int32 = -1
    private var isListening = false
    private var receiveThread: Thread?
    
    public var connectedPeers: [DMeshNode] {
        lock.lock()
        defer { lock.unlock() }
        return Array(peersMap.values)
    }
    
    public init(localNode: DMeshNode, port: UInt16? = nil) {
        self.localNode = localNode
        self.port = port ?? LocalSocketTopology.port(for: localNode.id) ?? 52001
    }
    
    deinit {
        stop()
    }
    
    public func start() throws {
        lock.lock()
        guard socketFd == -1 else {
            lock.unlock()
            return
        }
        
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else {
            lock.unlock()
            throw NSError(domain: "LocalSocketTransport", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to create UDP socket: \(errno)"])
        }
        
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
        
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        
        guard bindResult == 0 else {
            close(fd)
            lock.unlock()
            throw NSError(domain: "LocalSocketTransport", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to bind UDP port \(port): \(errno)"])
        }
        
        self.socketFd = fd
        self.isListening = true
        
        // Populate topology-configured neighbors as connected simulation peers
        let neighbors = LocalSocketTopology.configuredNeighbors(for: localNode.id)
        for n in neighbors {
            peersMap[n.id] = n
        }
        lock.unlock()
        
        // Notify delegate of initial topology
        for n in neighbors {
            delegate?.transport(self, didDiscoverNode: n)
            delegate?.transport(self, didChangeState: .connected, forNode: n)
        }
        
        // Background listening thread
        let thread = Thread { [weak self] in
            self?.receiveLoop()
        }
        thread.name = "dmesh.socket.\(localNode.id)"
        self.receiveThread = thread
        thread.start()
    }
    
    public func stop() {
        lock.lock()
        guard socketFd >= 0 else {
            lock.unlock()
            return
        }
        isListening = false
        let fd = socketFd
        socketFd = -1
        let oldPeers = Array(peersMap.values)
        peersMap.removeAll()
        lock.unlock()
        
        close(fd)
        
        for p in oldPeers {
            delegate?.transport(self, didChangeState: .disconnected, forNode: p)
            delegate?.transport(self, didLoseNode: p)
        }
    }
    
    public func send(data: Data, to recipient: DMeshNode) throws {
        lock.lock()
        let fd = socketFd
        let listening = isListening
        lock.unlock()
        
        guard listening && fd >= 0 else {
            throw NSError(domain: "LocalSocketTransport", code: 503, userInfo: [NSLocalizedDescriptionKey: "LocalSocketTransport is offline"])
        }
        
        // Enforce topology link rule: reject direct send if link is not allowed!
        guard LocalSocketTopology.isLinkAllowed(from: localNode.id, to: recipient.id) else {
            throw NSError(domain: "LocalSocketTransport", code: 403, userInfo: [NSLocalizedDescriptionKey: "Direct link \(localNode.id) -> \(recipient.id) is prohibited by topology"])
        }
        
        guard let destPort = LocalSocketTopology.port(for: recipient.id) else {
            throw NSError(domain: "LocalSocketTransport", code: 404, userInfo: [NSLocalizedDescriptionKey: "Unknown destination port for \(recipient.id)"])
        }
        
        try sendRawUDP(data: data, toPort: destPort, fd: fd)
    }
    
    public func broadcast(data: Data) throws {
        lock.lock()
        let fd = socketFd
        let listening = isListening
        let neighbors = LocalSocketTopology.configuredNeighbors(for: localNode.id)
        lock.unlock()
        
        guard listening && fd >= 0 else {
            throw NSError(domain: "LocalSocketTransport", code: 503, userInfo: [NSLocalizedDescriptionKey: "LocalSocketTransport is offline"])
        }
        
        for neighbor in neighbors {
            if let destPort = LocalSocketTopology.port(for: neighbor.id) {
                try? sendRawUDP(data: data, toPort: destPort, fd: fd)
            }
        }
    }
    
    private func sendRawUDP(data: Data, toPort destPort: UInt16, fd: Int32) throws {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = destPort.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        
        let sent = data.withUnsafeBytes { rawBuffer -> Int in
            guard let baseAddress = rawBuffer.baseAddress else { return -1 }
            return withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, baseAddress, data.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        
        if sent < 0 {
            throw NSError(domain: "LocalSocketTransport", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "UDP sendto failed on port \(destPort): \(errno)"])
        }
    }
    
    private func receiveLoop() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        
        while true {
            lock.lock()
            let fd = socketFd
            let active = isListening
            lock.unlock()
            
            guard active && fd >= 0 else { break }
            
            var senderAddr = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            
            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(fd, &buffer, buffer.count, 0, sa, &senderLen)
                }
            }
            
            if bytesRead <= 0 {
                // Socket closed or error
                break
            }
            
            let data = Data(buffer[0..<bytesRead])
            
            // Identify transmitting peer from sender port
            let senderPort = UInt16(bigEndian: senderAddr.sin_port)
            let directSenderId = LocalSocketTopology.nodeId(forPort: senderPort)
            
            // If the sender is known via topology, verify incoming link is permitted
            if let senderId = directSenderId {
                guard LocalSocketTopology.isLinkAllowed(from: senderId, to: localNode.id) else {
                    // Prohibited link violation: drop packet
                    continue
                }
            }
            
            let reportingId: String
            if let directSenderId = directSenderId {
                reportingId = directSenderId
            } else if let packet = try? DMeshPacket.decode(from: data) {
                reportingId = packet.sourceNode
            } else {
                reportingId = "UNKNOWN"
            }
            
            lock.lock()
            let peer = peersMap[reportingId] ?? LocalSocketTopology.configuredNeighbors(for: localNode.id).first(where: { $0.id == reportingId })
            lock.unlock()
            
            let reportingNode = peer ?? DMeshNode(
                id: reportingId,
                displayName: "Simulation \(reportingId)",
                nodeType: reportingId == "NODE-RESCUE" ? .rescueStation : (reportingId == "NODE-B" ? .relay : .survivor),
                connectionState: .connected,
                batteryLevel: 1.0,
                transportType: "LOCAL_UDP"
            )
            
            delegate?.transport(self, didReceiveData: data, fromNode: reportingNode)
        }
    }
}

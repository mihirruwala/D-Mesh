import Foundation
import SwiftUI
import Combine
import DMeshCore
import DMeshTransport
import DMeshMesh
import DMeshPersistence

@MainActor
public final class DMeshViewModel: ObservableObject {
    @Published public var localNode: DMeshNode
    @Published public var connectedPeers: [DMeshNode] = []
    public var peers: [DMeshNode] { connectedPeers }
    @Published public var messages: [PersistedMessageRecord] = []
    @Published public var emergencyQueue: [PersistedMessageRecord] = []
    @Published public var activeOutgoingSOS: PersistedMessageRecord?
    @Published public var logs: [String] = []
    @Published public var isRunning = false
    @Published public var lastKnownLocation: DMeshLocation?
    @Published public var activeRoutes: [String: [String]] = [:]
    
    // Battery monitoring
    public let batteryService = BatteryService.shared
    @Published public var batteryInfo: BatteryInfo
    
    // Developer Network Test Mode (Forced Relay)
    @Published public var isForcedRelayEnabled: Bool = false {
        didSet {
            meshEngine.routingEngine.isForcedRelayEnabled = isForcedRelayEnabled
            meshEngine.routingEngine.forcedRelayNodeId = forcedRelayTargetNodeId
            refreshData()
        }
    }
    @Published public var forcedRelayTargetNodeId: String = "NODE-B3F1" {
        didSet {
            meshEngine.routingEngine.forcedRelayNodeId = forcedRelayTargetNodeId
            refreshData()
        }
    }
    @Published public var isRouteTestInProgress: Bool = false
    @Published public var lastRouteTestResult: String?
    
    public var isForcedRelayAvailable: Bool {
        connectedPeers.contains(where: { $0.id == forcedRelayTargetNodeId })
    }
    
    public let meshEngine: MeshEngine
    public let locationService = LocationService.shared
    
    public init(
        nodeId: String? = nil,
        displayName: String = "Mobile Survivor",
        nodeType: DMeshNodeType = .survivor,
        storageDirectory: URL? = nil
    ) {
        let resolvedNodeId = nodeId ?? DMeshNode.loadOrCreatePersistentNodeId(for: nodeType)
        let initialBattery = BatteryService.shared.currentBatteryInfo
        self.batteryInfo = initialBattery
        
        let node = DMeshNode(
            id: resolvedNodeId,
            displayName: displayName,
            nodeType: nodeType,
            connectionState: .connected,
            lastSeen: Date(),
            batteryLevel: initialBattery.level,
            transportType: "AWDL_P2P"
        )
        self.localNode = node
        
        let transport = MultipeerTransport(localNode: node)
        self.meshEngine = MeshEngine(localNode: node, transport: transport, storageDirectory: storageDirectory)
        
        setupBindings()
    }
    
    private func setupBindings() {
        meshEngine.onPacketReceived = { [weak self] packet in
            Task { @MainActor [weak self] in
                self?.refreshData()
            }
        }
        
        meshEngine.onDeliveryStatusChanged = { [weak self] messageId, newStatus in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.activeOutgoingSOS?.id == messageId && (newStatus == .delivered || newStatus == .expired || newStatus == .failed) {
                    self.activeOutgoingSOS = nil
                }
                self.refreshData()
            }
        }
        
        meshEngine.onPeersUpdated = { [weak self] peers in
            Task { @MainActor [weak self] in
                self?.connectedPeers = peers
                self?.activeRoutes = self?.meshEngine.routingEngine.allKnownRoutes() ?? [:]
            }
        }
        
        DMeshLogger.shared.onLogEntry = { [weak self] entry in
            Task { @MainActor [weak self] in
                self?.logs.insert(entry, at: 0)
                if (self?.logs.count ?? 0) > 200 {
                    self?.logs.removeLast()
                }
            }
        }
        
        locationService.onLocationUpdated = { [weak self] loc in
            Task { @MainActor [weak self] in
                self?.lastKnownLocation = loc
            }
        }
        
        batteryService.onBatteryUpdated = { [weak self] info in
            Task { @MainActor [weak self] in
                self?.batteryInfo = info
                self?.localNode.batteryLevel = info.level
            }
        }
    }
    
    public func start() {
        do {
            try meshEngine.start()
            locationService.requestPermission()
            isRunning = true
            refreshData()
        } catch {
            DMeshLogger.shared.error("Failed to start mesh: \(error.localizedDescription)")
        }
    }
    
    public func stop() {
        meshEngine.stop()
        locationService.stopUpdating()
        isRunning = false
    }
    
    public func refreshData() {
        self.messages = meshEngine.messageStore.allMessages()
        
        // Active emergency queue strictly filters for in-flight / non-terminal SOS records.
        // Once delivered, expired, or failed, records leave the active emergency queue while remaining in messages history.
        self.emergencyQueue = messages.filter {
            $0.packet.messageType == .sos &&
            $0.status != .delivered &&
            $0.status != .expired &&
            $0.status != .failed
        }
        
        if let active = activeOutgoingSOS {
            if let updatedRecord = messages.first(where: { $0.id == active.id }) {
                if updatedRecord.status == .delivered || updatedRecord.status == .expired || updatedRecord.status == .failed {
                    self.activeOutgoingSOS = nil
                } else {
                    self.activeOutgoingSOS = updatedRecord
                }
            } else {
                self.activeOutgoingSOS = nil
            }
        }
        
        self.connectedPeers = meshEngine.transport.connectedPeers
        self.activeRoutes = meshEngine.routingEngine.allKnownRoutes()
    }
    
    public func sendSOS(category: String, details: String) {
        let cleanDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = cleanDetails.isEmpty ? "Immediate assistance required" : cleanDetails
        let payload = "[\(category.uppercased())] \(body)"
        let loc = locationService.lastKnownLocation
        
        do {
            let packet = try meshEngine.send(
                payload: payload,
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical,
                location: loc
            )
            if let record = meshEngine.messageStore.getRecord(messageId: packet.messageId) {
                self.activeOutgoingSOS = record
            }
            refreshData()
        } catch {
            DMeshLogger.shared.error("Failed to dispatch SOS: \(error.localizedDescription)")
        }
    }
    
    public func dismissActiveSOS() {
        self.activeOutgoingSOS = nil
        // Ensure UI state refreshes immediately
        refreshData()
    }
    
    // MARK: - Developer Network Test: Send Route Test
    public func sendForcedRouteTest() {
        guard isForcedRelayEnabled else {
            lastRouteTestResult = "Forced relay test mode is disabled"
            return
        }
        
        guard isForcedRelayAvailable else {
            lastRouteTestResult = "Relay unavailable: \(forcedRelayTargetNodeId) not connected"
            DMeshLogger.shared.error("[TEST] Route test aborted: \(forcedRelayTargetNodeId) is not connected")
            return
        }
        
        isRouteTestInProgress = true
        lastRouteTestResult = "Test in progress..."
        
        DMeshLogger.shared.routing("[TEST] Forced relay test started")
        DMeshLogger.shared.routing("[TEST] Source: \(localNode.id)")
        DMeshLogger.shared.routing("[TEST] Forced Next Hop: \(forcedRelayTargetNodeId)")
        DMeshLogger.shared.routing("[TEST] Final Destination: NODE-RESCUE")
        
        do {
            let packet = try meshEngine.send(
                payload: "[ROUTE_TEST] Multi-hop validation via \(forcedRelayTargetNodeId)",
                destination: "NODE-RESCUE",
                messageType: .message,
                priority: .urgent,
                location: locationService.lastKnownLocation
            )
            
            DMeshLogger.shared.routing("[TEST] Test packet dispatched: ID \(packet.messageId)")
            lastRouteTestResult = "Dispatched packet \(packet.messageId) via \(forcedRelayTargetNodeId)"
            refreshData()
            
            // Monitor status
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self else { return }
                self.isRouteTestInProgress = false
                if let record = self.meshEngine.messageStore.getRecord(messageId: packet.messageId) {
                    if record.status == .delivered {
                        self.lastRouteTestResult = "Delivered to NODE-RESCUE via \(self.forcedRelayTargetNodeId) (ACK received)"
                    } else if record.status == .forwarded {
                        self.lastRouteTestResult = "Forwarded to \(self.forcedRelayTargetNodeId) (awaiting ACK)"
                    }
                }
            }
        } catch {
            isRouteTestInProgress = false
            lastRouteTestResult = "Failed: \(error.localizedDescription)"
            DMeshLogger.shared.error("[TEST] Route test dispatch failed: \(error.localizedDescription)")
        }
    }
    
    // MARK: - App controls (mesh, relay, location, network refresh, export)
    @Published public private(set) var isMeshEnabled: Bool = true
    @Published public var isRelayEnabled: Bool = true {
        didSet { meshEngine.isRelayEnabled = isRelayEnabled }
    }
    /// Short status message for the UI to show as a toast. Cleared by the UI after display.
    @Published public var notice: String?

    /// Path from this phone to the rescue station, e.g. ["NODE-B1C2", "NODE-RESCUE"]. nil when no route is known.
    public var routeToRescue: [String]? {
        guard let path = activeRoutes["NODE-RESCUE"], !path.isEmpty else { return nil }
        return path
    }

    public func setMeshEnabled(_ enabled: Bool) {
        guard enabled != isMeshEnabled else { return }
        if enabled {
            start()
            isMeshEnabled = isRunning
            notice = isRunning ? "Mesh networking on" : "Couldn't start the mesh"
        } else {
            stopTrialBatch()
            stop()
            connectedPeers = []
            activeRoutes = [:]
            isMeshEnabled = false
            notice = "Mesh networking off. New messages will wait in the queue."
        }
    }

    /// Re-announces routes to neighbours and retries anything waiting in the store-and-forward queue.
    public func refreshNetwork() {
        guard isRunning else { notice = "Turn mesh networking on first"; return }
        meshEngine.broadcastRouteAdvertisement()
        meshEngine.flushQueuedMessages()
        refreshData()
        notice = connectedPeers.isEmpty ? "Searching for nearby phones…" : "Found \(connectedPeers.count) nearby \(connectedPeers.count == 1 ? "phone" : "phones")"
    }

    public func refreshLocation() {
        locationService.requestPermission()
        locationService.startUpdating()
        if let loc = locationService.lastKnownLocation { lastKnownLocation = loc }
    }

    /// Sends an SOS with category and head-count. Returns false if it could not be created.
    @discardableResult
    public func sendSOS(category: String, people: Int, details: String) -> Bool {
        let cleanDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let headcount = people == 1 ? "1 person" : "\(people) people"
        let body = cleanDetails.isEmpty ? headcount : "\(headcount). \(cleanDetails)"
        do {
            let packet = try meshEngine.send(
                payload: "[\(category.uppercased())] \(body)",
                destination: "NODE-RESCUE",
                messageType: .sos,
                priority: .critical,
                location: locationService.lastKnownLocation ?? lastKnownLocation
            )
            activeOutgoingSOS = meshEngine.messageStore.getRecord(messageId: packet.messageId)
            refreshData()
            notice = routeToRescue == nil ? "SOS saved. It will send as soon as a route appears." : "SOS sent"
            return true
        } catch {
            DMeshLogger.shared.error("Failed to dispatch SOS: \(error.localizedDescription)")
            notice = "Couldn't send SOS: \(error.localizedDescription)"
            return false
        }
    }

    /// Sends this phone's current GPS position to the rescue station.
    @discardableResult
    public func shareLocation() -> Bool {
        guard let loc = locationService.lastKnownLocation ?? lastKnownLocation else {
            refreshLocation()
            notice = "Waiting for a GPS fix. Try again in a few seconds."
            return false
        }
        do {
            try meshEngine.send(
                payload: "[LOCATION] Shared location",
                destination: "NODE-RESCUE",
                messageType: .message,
                priority: .urgent,
                location: loc
            )
            refreshData()
            notice = "Location shared with the rescue station"
            return true
        } catch {
            notice = "Couldn't share location: \(error.localizedDescription)"
            return false
        }
    }

    /// Sends a text message. Destination "*" reaches every phone in range; otherwise a node ID.
    @discardableResult
    public func sendText(_ text: String, to destination: String) -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        do {
            try meshEngine.send(payload: body, destination: destination, messageType: .message,
                                priority: .routine, location: nil)
            refreshData()
            notice = destination == "*" ? "Message sent to everyone nearby" : "Message sent"
            return true
        } catch {
            notice = "Couldn't send: \(error.localizedDescription)"
            return false
        }
    }

    /// Relay phones a delivered message actually went through (0 = direct). nil = not delivered yet or unknown.
    public func relaysUsed(for messageId: String) -> Int? {
        guard let entry = meshEngine.deliveryLog.entries(for: messageId).last(where: { $0.event == .delivered }),
              entry.hopCount >= 0 else { return nil }
        return entry.hopCount
    }

    /// Relays on the current route to the rescue station (0 = direct). nil = no route.
    public var currentRelayCount: Int? {
        if isForcedRelayEnabled { return isForcedRelayAvailable ? 1 : nil }
        return routeToRescue.map { max(0, $0.count - 1) }
    }

    /// Relays a trial setup expects: NORELAY = no route, 1HOP = direct, 2HOP = 1 relay, 3HOP = 2 relays.
    public static func expectedRelays(forTrial label: String) -> Int? {
        switch label { case "1HOP": return 0; case "2HOP": return 1; case "3HOP": return 2; default: return nil }
    }

    /// True when the live route matches the chosen trial setup.
    public var trialMatchesRoute: Bool {
        if trialLabel == "NORELAY" { return currentRelayCount == nil }
        return currentRelayCount == Self.expectedRelays(forTrial: trialLabel)
    }

    /// Log files saved in the app's Documents folder, for sharing.
    public var exportableFiles: [URL] {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return ["dmesh_delivery_log.json", "dmesh_trials.csv", "dmesh_messages.json"]
            .map { dir.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Field Trial Runner (physical multi-hop measurement)
    @Published public var trialLabel: String = "1HOP"
    @Published public var trialCount: Int = 30
    @Published public var trialIntervalSeconds: Double = 4
    @Published public var trialProgress: Int = 0
    @Published public var isTrialRunning: Bool = false
    private var trialTimer: Timer?

    private var trialsFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return dir.appendingPathComponent("dmesh_trials.csv")
    }

    private func appendTrialRow(_ row: String) {
        let url = trialsFileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            let header = "messageId,label,index,sentAtMs,batteryAtSend,node,forcedVia\n"
            try? header.data(using: .utf8)?.write(to: url)
        }
        if let handle = try? FileHandle(forWritingTo: url), let data = (row + "\n").data(using: .utf8) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        }
    }

    /// Sends `trialCount` test messages to NODE-RESCUE, one every `trialIntervalSeconds`,
    /// and records each message ID with the trial label so results can be matched to the delivery log.
    public func startTrialBatch() {
        guard !isTrialRunning else { return }
        let label = trialLabel.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let total = max(1, trialCount)
        isTrialRunning = true
        trialProgress = 0
        DMeshLogger.shared.routing("[TRIAL] Starting batch \(label): \(total) messages every \(trialIntervalSeconds)s")
        trialTimer = Timer.scheduledTimer(withTimeInterval: trialIntervalSeconds, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let index = self.trialProgress + 1
            do {
                let packet = try self.meshEngine.send(
                    payload: "[TRIAL \(label) #\(index)]",
                    destination: "NODE-RESCUE",
                    messageType: .message,
                    priority: .routine,
                    location: self.locationService.lastKnownLocation ?? self.lastKnownLocation
                )
                let sentMs = Int64(Date().timeIntervalSince1970 * 1000)
                let battery = self.batteryService.currentBatteryInfo.level.map { String(format: "%.3f", $0) } ?? ""
                let forced = (self.isForcedRelayEnabled && self.isForcedRelayAvailable) ? self.forcedRelayTargetNodeId : ""
                self.appendTrialRow("\(packet.messageId),\(label),\(index),\(sentMs),\(battery),\(self.localNode.id),\(forced)")
            } catch {
                DMeshLogger.shared.error("[TRIAL] Send failed: \(error.localizedDescription)")
            }
            self.trialProgress = index
            self.refreshData()
            if index >= total {
                timer.invalidate()
                self.isTrialRunning = false
                DMeshLogger.shared.routing("[TRIAL] Batch \(label) finished")
            }
        }
    }

    public func stopTrialBatch() {
        trialTimer?.invalidate()
        trialTimer = nil
        isTrialRunning = false
    }

    public func sendMessage(payload: String, destination: String = "*") {
        do {
            try meshEngine.send(
                payload: payload,
                destination: destination,
                messageType: .message,
                priority: .routine,
                location: locationService.lastKnownLocation
            )
            refreshData()
        } catch {
            DMeshLogger.shared.error("Failed to dispatch message: \(error.localizedDescription)")
        }
    }
}

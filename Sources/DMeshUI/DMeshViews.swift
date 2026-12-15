import SwiftUI
import DMeshCore
import DMeshPersistence

// MARK: - Status Badge Component
public struct DeliveryBadge: View {
    public let status: DMeshDeliveryStatus
    
    public init(status: DMeshDeliveryStatus) {
        self.status = status
    }
    
    public var body: some View {
        Text(status.rawValue)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(backgroundColor.opacity(0.2))
            .foregroundColor(backgroundColor)
            .clipShape(Capsule())
    }
    
    private var backgroundColor: Color {
        switch status {
        case .created: return .gray
        case .queued: return .orange
        case .forwarded: return .blue
        case .received: return .purple
        case .delivered: return .green
        case .failed: return .red
        case .expired: return .secondary
        }
    }
}

// MARK: - 1. Home View
public struct DMeshHomeView: View {
    @ObservedObject public var viewModel: DMeshViewModel
    @State private var showingSOSConfirmation = false
    @State private var selectedTab = 0
    
    public init(viewModel: DMeshViewModel) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                // Network Status Banner
                HStack {
                    Circle()
                        .fill(viewModel.connectedPeers.isEmpty ? Color.orange : Color.green)
                        .frame(width: 12, height: 12)
                    VStack(alignment: .leading) {
                        Text(viewModel.connectedPeers.isEmpty ? "SEARCHING FOR PEERS" : "P2P MESH ACTIVE")
                            .font(.headline)
                        Text("\(viewModel.connectedPeers.count) connected peer(s) in radio range")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(viewModel.localNode.id)
                        .font(.caption.monospaced())
                        .padding(6)
                        .background(Color.secondary.opacity(0.15))
                        .cornerRadius(6)
                }
                .padding()
                .background(Color.secondary.opacity(0.1))
                .cornerRadius(12)
                
                // Big SOS Trigger Button
                Button(action: {
                    showingSOSConfirmation = true
                }) {
                    VStack(spacing: 8) {
                        Image(systemName: "sos.circle.fill")
                            .font(.system(size: 72))
                        Text("BROADCAST SOS")
                            .font(.title2.bold())
                        Text("Tap to dispatch emergency alert with GPS")
                            .font(.caption)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .background(Color.red)
                    .cornerRadius(20)
                    .shadow(color: .red.opacity(0.4), radius: 10, y: 5)
                }
                .confirmationDialog("Confirm Emergency SOS", isPresented: $showingSOSConfirmation, titleVisibility: .visible) {
                    Button("Medical Emergency", role: .destructive) {
                        viewModel.sendSOS(category: "MEDICAL", details: "Immediate medical assistance required")
                    }
                    Button("Trapped / Structural Collapse", role: .destructive) {
                        viewModel.sendSOS(category: "TRAPPED", details: "Trapped under debris / collapse")
                    }
                    Button("Fire / Smoke Hazard", role: .destructive) {
                        viewModel.sendSOS(category: "FIRE", details: "Fire and smoke hazard in immediate sector")
                    }
                    Button("Cancel", role: .cancel) {}
                }
                
                // Recent Messages / Queue Preview
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent Emergency Dispatch Status")
                        .font(.headline)
                    
                    if viewModel.emergencyQueue.isEmpty {
                        Text("No active SOS broadcasts on record.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        List(viewModel.emergencyQueue.prefix(5)) { record in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.packet.payload)
                                        .font(.subheadline.bold())
                                    Text("To: \(record.packet.destinationNode) | Hops: \(record.packet.hopCount)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                DeliveryBadge(status: record.status)
                            }
                        }
                        .listStyle(.plain)
                    }
                }
                
                Spacer()
            }
            .padding()
            .navigationTitle("D-MESH Offline")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: { viewModel.refreshData() }) {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }
}

// MARK: - 2. SOS Dedicated Screen
public struct DMeshSOSView: View {
    @ObservedObject public var viewModel: DMeshViewModel
    @State private var category = "MEDICAL"
    @State private var customDetails = ""
    
    public init(viewModel: DMeshViewModel) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        NavigationStack {
            Form {
                Section("Emergency Triage") {
                    Picker("Emergency Category", selection: $category) {
                        Text("Medical Emergency").tag("MEDICAL")
                        Text("Trapped / Collapse").tag("TRAPPED")
                        Text("Severe Injury").tag("INJURY")
                        Text("Fire Hazard").tag("FIRE")
                        Text("Supplies / Water").tag("SUPPLIES")
                    }
                    TextField("Additional details (e.g. 2nd floor stairwell)", text: $customDetails)
                }
                
                Section("Location Telemetry") {
                    if let loc = viewModel.lastKnownLocation {
                        HStack {
                            Text("Latitude")
                            Spacer()
                            Text(String(format: "%.5f", loc.latitude)).font(.callout.monospaced())
                        }
                        HStack {
                            Text("Longitude")
                            Spacer()
                            Text(String(format: "%.5f", loc.longitude)).font(.callout.monospaced())
                        }
                        HStack {
                            Text("Accuracy")
                            Spacer()
                            Text("±\(String(format: "%.1f", loc.accuracy)) meters").foregroundColor(.secondary)
                        }
                    } else {
                        Text("Acquiring GPS fix... (or Location Unavailable)")
                            .foregroundColor(.orange)
                    }
                }
                
                Section {
                    Button(action: {
                        viewModel.sendSOS(category: category, details: customDetails.isEmpty ? "Emergency assistance required" : customDetails)
                        customDetails = ""
                    }) {
                        HStack {
                            Spacer()
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("TRANSMIT EMERGENCY SOS")
                                .bold()
                            Spacer()
                        }
                        .foregroundColor(.white)
                        .padding(.vertical, 10)
                    }
                    .listRowBackground(Color.red)
                }
            }
            .navigationTitle("Emergency SOS")
        }
    }
}

// MARK: - 3. Nodes Screen
public struct DMeshNodesView: View {
    @ObservedObject public var viewModel: DMeshViewModel
    
    public init(viewModel: DMeshViewModel) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        NavigationStack {
            List {
                Section("Local Node Identity") {
                    HStack {
                        Text("Node ID")
                        Spacer()
                        Text(viewModel.localNode.id).font(.headline.monospaced())
                    }
                    HStack {
                        Text("Role")
                        Spacer()
                        Text(viewModel.localNode.nodeType.rawValue)
                    }
                    HStack {
                        Text("Radio Transport")
                        Spacer()
                        Text(viewModel.localNode.transportType)
                    }
                }
                
                Section("Direct Peers in Radio Range (\(viewModel.connectedPeers.count))") {
                    if viewModel.connectedPeers.isEmpty {
                        Text("No peers directly in radio range. Keep Wi-Fi and Bluetooth active.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(viewModel.connectedPeers) { peer in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(peer.id).font(.headline.monospaced())
                                    Text("\(peer.nodeType.rawValue) • \(peer.displayName)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(peer.connectionState.rawValue)
                                    .font(.caption2.bold())
                                    .foregroundColor(.green)
                            }
                        }
                    }
                }
                
                Section("Known Multi-Hop Routing Paths") {
                    if viewModel.activeRoutes.isEmpty {
                        Text("No multi-hop routes discovered yet.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(Array(viewModel.activeRoutes.keys.sorted()), id: \.self) { dest in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Destination: \(dest)").font(.subheadline.bold())
                                if let path = viewModel.activeRoutes[dest] {
                                    Text("Path: LOCAL → " + path.joined(separator: " → "))
                                        .font(.caption.monospaced())
                                        .foregroundColor(.blue)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Mesh Nodes")
        }
    }
}

// MARK: - 4. Diagnostics View
public struct DMeshDiagnosticsView: View {
    @ObservedObject public var viewModel: DMeshViewModel
    
    public init(viewModel: DMeshViewModel) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        NavigationStack {
            VStack {
                HStack(spacing: 20) {
                    VStack {
                        Text("\(viewModel.messages.count)").font(.title.bold())
                        Text("Total Messages").font(.caption).foregroundColor(.secondary)
                    }
                    Divider().frame(height: 30)
                    VStack {
                        Text("\(viewModel.connectedPeers.count)").font(.title.bold())
                        Text("Active Links").font(.caption).foregroundColor(.secondary)
                    }
                    Divider().frame(height: 30)
                    VStack {
                        Text("\(viewModel.emergencyQueue.filter { $0.status == .queued }.count)").font(.title.bold())
                        Text("Queued Messages").font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding()
                .background(Color.secondary.opacity(0.1))
                .cornerRadius(12)
                .padding(.horizontal)
                
                List(viewModel.logs, id: \.self) { log in
                    Text(log)
                        .font(.system(.caption2, design: .monospaced))
                }
                .listStyle(.plain)
            }
            .navigationTitle("Diagnostics & Logs")
        }
    }
}

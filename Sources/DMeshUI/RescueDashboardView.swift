import SwiftUI
import DMeshCore
import DMeshPersistence

public struct RescueDashboardView: View {
    @ObservedObject public var viewModel: DMeshViewModel
    @StateObject private var tacticalVM: TacticalMapViewModel
    @State private var selectedEmergencyId: String?
    @State private var viewMode: DashboardViewMode = .locationIntel
    
    public enum DashboardViewMode: String, CaseIterable, Identifiable {
        case locationIntel = "Location Intelligence"
        case triage = "Emergency Queue"
        public var id: String { rawValue }
    }
    
    public init(viewModel: DMeshViewModel) {
        self.viewModel = viewModel
        _tacticalVM = StateObject(wrappedValue: TacticalMapViewModel(meshViewModel: viewModel))
    }
    
    public var body: some View {
        NavigationSplitView {
            // Sidebar: Connected Nodes & Metrics
            List {
                Section("Base Station Status") {
                    HStack {
                        Circle().fill(Color.green).frame(width: 10, height: 10)
                        Text(viewModel.localNode.id).font(.headline.monospaced())
                        Spacer()
                        Text("RESCUE STATION").font(.caption2.bold()).foregroundColor(.blue)
                    }
                    HStack {
                        Text("Active Direct Links")
                        Spacer()
                        Text("\(viewModel.connectedPeers.count)").bold()
                    }
                    HStack {
                        Text("Emergencies Received")
                        Spacer()
                        Text("\(viewModel.emergencyQueue.count)").bold().foregroundColor(.red)
                    }
                }
                
                Section("Live Participating Nodes") {
                    if viewModel.connectedPeers.isEmpty {
                        Text("Searching for peer nodes...").font(.caption).foregroundColor(.secondary)
                    } else {
                        ForEach(viewModel.connectedPeers) { peer in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(peer.id).font(.subheadline.monospaced())
                                    Spacer()
                                    Text(peer.nodeType.rawValue).font(.caption2)
                                }
                                Text("Last seen: \(peer.lastSeen.formatted(date: .omitted, time: .standard))")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                
                Section("Topology Graph") {
                    ForEach(Array(viewModel.activeRoutes.keys.sorted()), id: \.self) { dest in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Node: \(dest)").font(.caption.bold())
                            if let route = viewModel.activeRoutes[dest] {
                                Text("Hop chain: " + route.joined(separator: " ➔ "))
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("D-MESH Command")
        } detail: {
            // Main Panel: Tactical 3D Map or Emergency Response Grid
            VStack(spacing: 0) {
                // Header Bar
                HStack {
                    VStack(alignment: .leading) {
                        Text("RESCUE CONTROL CENTER")
                            .font(.title2.bold())
                        Text("Real-time offline emergency response triage")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    
                    Picker("View Mode", selection: $viewMode) {
                        ForEach(DashboardViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 250)
                    
                    Button("Refresh") {
                        viewModel.refreshData()
                        tacticalVM.refreshTacticalState()
                    }
                }
                .padding()
                .background(Color.secondary.opacity(0.08))
                
                Divider()
                
                if viewMode == .locationIntel {
                    TacticalMapView(tacticalVM: tacticalVM)
                } else {
                    // Emergency Feed
                    VStack(alignment: .leading) {
                        Text("ACTIVE EMERGENCY QUEUE (\(viewModel.emergencyQueue.count))")
                            .font(.headline)
                            .padding([.top, .horizontal])
                    
                    if viewModel.emergencyQueue.isEmpty {
                        VStack(spacing: 12) {
                            Spacer()
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 48))
                                .foregroundColor(.green)
                            Text("No pending emergency dispatches")
                                .font(.headline)
                            Text("The mesh is actively listening for incoming survivor beacons.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        List(viewModel.emergencyQueue) { record in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: "exclamationmark.octagon.fill")
                                        .foregroundColor(.red)
                                    Text("SOURCE: \(record.packet.sourceNode)")
                                        .font(.headline.monospaced())
                                    Spacer()
                                    DeliveryBadge(status: record.status)
                                }
                                
                                Text(record.packet.payload)
                                    .font(.body.bold())
                                
                                HStack(spacing: 16) {
                                    if let loc = record.packet.location {
                                        Text("📍 GPS: \(String(format: "%.4f", loc.latitude)), \(String(format: "%.4f", loc.longitude)) (±\(Int(loc.accuracy))m)")
                                            .font(.caption.monospaced())
                                            .foregroundColor(.blue)
                                    } else {
                                        Text("📍 GPS: UNAVAILABLE")
                                            .font(.caption.monospaced())
                                            .foregroundColor(.secondary)
                                    }
                                    
                                    Text("Hops: \(record.packet.hopCount)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    
                                    Text("Time: \(record.createdDate.formatted(date: .omitted, time: .standard))")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                
                Divider()
                
                // Bottom Console Log
                VStack(alignment: .leading, spacing: 4) {
                    Text("P2P Telemetry Stream")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                        .padding(.horizontal)
                    
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(viewModel.logs.prefix(20), id: \.self) { log in
                                Text(log)
                                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                                    .foregroundColor(.primary)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .frame(height: 120)
                    .background(Color.secondary.opacity(0.05))
                }
                }
            }
        }
    }
}

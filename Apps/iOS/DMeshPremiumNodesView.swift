// Nodes screen: the live mesh, nearby phones, network settings, field trials and log export.
import SwiftUI
import UIKit
import DMeshCore
import DMeshUI

struct NodesScreen: View {
    @ObservedObject var vm: DMeshViewModel
    @State private var showDeveloper = false
    @State private var confirmMismatch = false

    private var routeDescription: String {
        guard let n = vm.currentRelayCount else { return "No route to the rescue station" }
        return n == 0 ? "Direct to the rescue station" : "Through \(n) relay \(n == 1 ? "phone" : "phones")"
    }
    private var expectedDescription: String {
        switch vm.trialLabel {
        case "NORELAY": return "no route"
        case "1HOP": return "a direct link"
        case "2HOP": return "1 relay phone"
        default: return "2 relay phones"
        }
    }

    private var localId: String { vm.localNode.id }

    private struct Row: Identifiable { let id: String; let hops: Int; let peer: DMeshNode? }

    private var rows: [Row] {
        var out: [Row] = vm.connectedPeers.map { Row(id: $0.id, hops: 1, peer: $0) }
        let direct = Set(out.map(\.id))
        for (dest, path) in vm.activeRoutes where !direct.contains(dest) && dest != localId {
            out.append(Row(id: dest, hops: path.count, peer: nil))
        }
        return out.sorted { ($0.id == "NODE-RESCUE" ? 0 : 1, $0.hops, $0.id) < ($1.id == "NODE-RESCUE" ? 0 : 1, $1.hops, $1.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenTitle(title: "Nodes", subtitle: "Phones this device can reach") {
                    Button { Haptics.tap(); vm.refreshNetwork() } label: {
                        Label("Scan", systemImage: "dot.radiowaves.left.and.right").font(.system(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent).tint(DS.blue).buttonBorderShape(.capsule)
                    .disabled(!vm.isMeshEnabled)
                }

                Card {
                    if rows.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash").font(.system(size: 30)).foregroundStyle(DS.muted)
                            Text(vm.isMeshEnabled ? "No phones in range yet" : "Mesh networking is off")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.ink)
                            Text(vm.isMeshEnabled ? "Keep D-MESH open on nearby phones with Wi-Fi and Bluetooth on."
                                                  : "Turn it on below to find nearby phones.")
                                .font(.system(size: 13)).foregroundStyle(DS.muted).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                    } else {
                        MeshGraph(localId: localId, directPeers: vm.connectedPeers.map(\.id), routes: vm.activeRoutes)
                    }
                }

                if !rows.isEmpty {
                    SectionLabel(text: "Reachable")
                    Card(padding: 12) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Divider() }
                            nodeRow(r)
                        }
                    }
                }

                SectionLabel(text: "Network")
                Card(padding: 14) {
                    Toggle(isOn: Binding(get: { vm.isMeshEnabled }, set: { vm.setMeshEnabled($0) })) {
                        settingText("Mesh networking", "Find and talk to nearby phones")
                    }
                    Divider()
                    Toggle(isOn: $vm.isRelayEnabled) {
                        settingText("Relay for others", "Pass on messages this phone didn't send")
                    }
                    .disabled(!vm.isMeshEnabled)
                    Divider()
                    HStack {
                        settingText("Hop limit (TTL)", "Messages stop after this many hops")
                        Spacer()
                        Text("8").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.ink)
                    }
                    Divider()
                    HStack {
                        settingText("This phone", localId)
                        Spacer()
                        Button("Copy ID") { UIPasteboard.general.string = localId; vm.notice = "Node ID copied" }
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .tint(DS.blue)

                SectionLabel(text: "Field trial")
                trialCard

                SectionLabel(text: "Logs")
                Card(padding: 14) {
                    Text("Delivery log, trial results and message history, for analysis on a computer.")
                        .font(.system(size: 13)).foregroundStyle(DS.muted)
                    let files = vm.exportableFiles
                    if files.isEmpty {
                        Text("No logs yet. Send a message or run a trial first.").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.ink)
                    } else {
                        ShareLink(items: files) {
                            Label("Export \(files.count) log \(files.count == 1 ? "file" : "files")", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }

                DisclosureGroup(isExpanded: $showDeveloper) {
                    developerCard.padding(.top, 8)
                } label: {
                    Text("Developer tools").font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.muted)
                }
                .tint(DS.muted)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .clipped() // keep content from sliding under the status bar
        .background(DS.bg.ignoresSafeArea())
        .onChange(of: vm.isForcedRelayEnabled) { _ in pickRelayIfNeeded() }
        .onChange(of: vm.connectedPeers.map(\.id)) { _ in pickRelayIfNeeded() }
    }

    // MARK: Pieces

    private func settingText(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(DS.ink)
            Text(sub).font(.system(size: 12)).foregroundStyle(DS.muted).lineLimit(2)
        }
    }

    private func nodeRow(_ r: Row) -> some View {
        let isRescue = r.id == "NODE-RESCUE"
        return HStack(spacing: 12) {
            Image(systemName: isRescue ? "cross.case.fill" : "iphone")
                .foregroundStyle(isRescue ? DS.red : DS.blue)
                .frame(width: 36, height: 36)
                .background((isRescue ? DS.red : DS.blue).opacity(0.12))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(isRescue ? "Rescue station" : (r.peer?.displayName ?? "Phone \(NodeLabel.short(r.id))"))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.ink).lineLimit(1)
                Text(detailLine(r)).font(.system(size: 12)).foregroundStyle(DS.muted)
            }
            Spacer()
            Pill(text: r.hops == 1 ? "Direct" : "\(r.hops) hops",
                 color: r.hops == 1 ? DS.green : DS.blue,
                 soft: r.hops == 1 ? DS.greenSoft : DS.blueSoft, dot: false)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func detailLine(_ r: Row) -> String {
        var parts = [NodeLabel.short(r.id)]
        if let p = r.peer {
            if let b = p.batteryLevel, b >= 0 { parts.append("battery \(Int((b * 100).rounded()))%") }
            parts.append("seen \(p.lastSeen.relativeText)")
        } else if let via = vm.activeRoutes[r.id]?.first {
            parts.append("via \(NodeLabel.short(via))")
        }
        return parts.joined(separator: " · ")
    }

    private var trialCard: some View {
        Card(padding: 14) {
            Text("Sends test messages to the rescue station so you can measure delivery rate and delay.")
                .font(.system(size: 13)).foregroundStyle(DS.muted)
            Picker("Setup", selection: $vm.trialLabel) {
                Text("No relay").tag("NORELAY")
                Text("1 hop").tag("1HOP")
                Text("2 hop").tag("2HOP")
                Text("3 hop").tag("3HOP")
            }
            .pickerStyle(.segmented)
            .disabled(vm.isTrialRunning)
            Stepper(value: $vm.trialCount, in: 5...100, step: 5) {
                Text("Messages: \(vm.trialCount)").font(.system(size: 15, weight: .medium))
            }
            .disabled(vm.isTrialRunning)
            Toggle(isOn: $vm.isForcedRelayEnabled) {
                settingText("Route through a relay phone", "Skips the direct link, as if the rescue station were out of range")
            }
            .tint(DS.blue)
            .disabled(vm.isTrialRunning)
            if vm.isForcedRelayEnabled {
                if vm.connectedPeers.filter({ $0.id != "NODE-RESCUE" }).isEmpty {
                    Text("No relay phone in range yet. Open D-MESH on the other phone.")
                        .font(.system(size: 13)).foregroundStyle(DS.amber)
                } else {
                    Picker("Relay phone", selection: $vm.forcedRelayTargetNodeId) {
                        ForEach(vm.connectedPeers.filter { $0.id != "NODE-RESCUE" }, id: \.id) {
                            Text("Phone \(NodeLabel.short($0.id))").tag($0.id)
                        }
                    }
                    .disabled(vm.isTrialRunning)
                }
            }
            HStack(spacing: 8) {
                Image(systemName: vm.trialMatchesRoute ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(vm.trialMatchesRoute ? DS.green : DS.amber)
                Text(vm.trialMatchesRoute ? "Current route: \(routeDescription)"
                                          : "Current route: \(routeDescription). This setup needs \(expectedDescription).")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(DS.ink)
            }
            if vm.isTrialRunning {
                ProgressView(value: Double(vm.trialProgress), total: Double(max(vm.trialCount, 1))) {
                    Text("Sent \(vm.trialProgress) of \(vm.trialCount)").font(.system(size: 13))
                }
                .tint(DS.blue)
            }
            Button {
                Haptics.tap()
                if vm.isTrialRunning { vm.stopTrialBatch() }
                else if vm.trialMatchesRoute { vm.startTrialBatch() }
                else { confirmMismatch = true }
            } label: {
                Text(vm.isTrialRunning ? "Stop trial" : "Run \(vm.trialCount) messages (one every \(Int(vm.trialIntervalSeconds)) s)")
            }
            .buttonStyle(PrimaryButtonStyle(color: vm.isTrialRunning ? DS.red : DS.blue))
            .disabled(!vm.isMeshEnabled && !vm.isTrialRunning)
            .confirmationDialog("Route doesn't match this setup", isPresented: $confirmMismatch, titleVisibility: .visible) {
                Button("Run anyway") { vm.startTrialBatch() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Right now: \(routeDescription). \(vm.trialLabel) needs \(expectedDescription). Results will be labelled \(vm.trialLabel) but the log records the real path.")
            }
        }
    }

    private func pickRelayIfNeeded() {
        let relays = vm.connectedPeers.filter { $0.id != "NODE-RESCUE" }
        if vm.isForcedRelayEnabled, !relays.contains(where: { $0.id == vm.forcedRelayTargetNodeId }), let first = relays.first {
            vm.forcedRelayTargetNodeId = first.id
        }
    }

    private var developerCard: some View {
        Card(padding: 14) {
            Toggle(isOn: $vm.isForcedRelayEnabled) {
                settingText("Force a relay", "Send route tests through one chosen phone")
            }
            .tint(DS.blue)
            if vm.isForcedRelayEnabled {
                if vm.connectedPeers.isEmpty {
                    Text("No phones in range to relay through.").font(.system(size: 13)).foregroundStyle(DS.muted)
                } else {
                    Picker("Relay through", selection: $vm.forcedRelayTargetNodeId) {
                        ForEach(vm.connectedPeers, id: \.id) { Text("Phone \(NodeLabel.short($0.id))").tag($0.id) }
                    }
                    Button("Send route test") { Haptics.tap(); vm.sendForcedRouteTest() }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!vm.isForcedRelayAvailable || vm.isRouteTestInProgress)
                }
                if let r = vm.lastRouteTestResult {
                    Text(r).font(.system(size: 12)).foregroundStyle(DS.muted)
                }
            }
        }

    }
}

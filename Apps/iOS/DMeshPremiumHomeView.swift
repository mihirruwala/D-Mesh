// Home screen: network status at a glance, the SOS shortcut and recent activity.
import SwiftUI
import DMeshCore
import DMeshUI
import DMeshPersistence

struct HomeScreen: View {
    @ObservedObject var vm: DMeshViewModel
    @Binding var tab: AppTab
    @Binding var openMessage: String?

    private var localId: String { vm.localNode.id }

    private var networkState: (String, Color, Color) {
        if !vm.isMeshEnabled { return ("Offline", DS.muted, DS.line) }
        if vm.routeToRescue != nil { return ("Ready", DS.green, DS.greenSoft) }
        if !vm.connectedPeers.isEmpty { return ("Connected", DS.blue, DS.blueSoft) }
        return ("Searching", DS.amber, DS.amberSoft)
    }

    private var visibleMessages: [MessageInfo] {
        vm.messages
            .filter { $0.packet.messageType == .sos || $0.packet.messageType == .message }
            .sorted { $0.createdDate > $1.createdDate }
            .map { MessageInfo(record: $0, localId: localId) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                hero
                stats
                if let sos = vm.activeOutgoingSOS { activeSOS(sos) }
                sosShortcut
                recent
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .clipped() // keep content from sliding under the status bar
        .background(DS.bg.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.blue)
                Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("D-MESH").font(.system(size: 17, weight: .heavy)).foregroundStyle(DS.ink)
                Text("Disaster Resilient Emergency Network").font(.system(size: 11)).foregroundStyle(DS.muted)
            }
            Spacer()
            let s = networkState
            Pill(text: s.0, color: s.1, soft: s.2)
        }
        .padding(.top, 8)
    }

    private var hero: some View {
        Card {
            Text("Stay connected.\nStay safe.").font(.system(size: 26, weight: .bold)).foregroundStyle(DS.ink)
            Text("Phones pass messages to each other when there is no signal, no Wi-Fi and no server.")
                .font(.system(size: 14)).foregroundStyle(DS.muted)
            if let path = vm.routeToRescue {
                RouteStrip(path: [localId] + path, localId: localId)
                Text("Route to rescue station: \(path.count) \(path.count == 1 ? "hop" : "hops")")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(DS.green)
            } else {
                Label(vm.isMeshEnabled ? "No route to a rescue station yet. Messages wait until one appears."
                                       : "Mesh is off. Turn it on in Nodes.",
                      systemImage: "info.circle")
                    .font(.system(size: 13)).foregroundStyle(DS.muted)
            }
        }
    }

    private var stats: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            StatTile(icon: "antenna.radiowaves.left.and.right", label: "Network", value: networkState.0, tint: networkState.1 == DS.muted ? DS.muted : DS.blue)
            StatTile(icon: "iphone.radiowaves.left.and.right", label: "Phones in range", value: "\(vm.connectedPeers.count)")
            StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", label: "Known routes", value: "\(vm.activeRoutes.count)")
            StatTile(icon: batteryIcon, label: "Battery", value: vm.batteryInfo.formattedPercentage, tint: DS.green)
        }
    }

    private var batteryIcon: String {
        guard let l = vm.batteryInfo.level else { return "battery.100" }
        switch l { case ..<0.15: return "battery.0"; case ..<0.4: return "battery.25"; case ..<0.65: return "battery.50"; case ..<0.9: return "battery.75"; default: return "battery.100" }
    }

    private func activeSOS(_ rec: PersistedMessageRecord) -> some View {
        let info = MessageInfo(record: rec, localId: localId)
        return Button {
            Haptics.tap(); openMessage = rec.id; tab = .messages
        } label: {
            Card {
                HStack {
                    Label("Your SOS", systemImage: "sos").font(.system(size: 15, weight: .bold)).foregroundStyle(DS.red)
                    Spacer()
                    StatusBadge(status: rec.status, outgoing: true)
                }
                Text(info.body).font(.system(size: 14)).foregroundStyle(DS.ink).lineLimit(2)
            }
        }
        .buttonStyle(.plain)
    }

    private var sosShortcut: some View {
        Button { Haptics.tap(); tab = .sos } label: {
            HStack(spacing: 14) {
                Text("SOS").font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                    .frame(width: 52, height: 52).background(DS.red).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Send SOS").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.ink)
                    Text("Share your location and alert nearby phones").font(.system(size: 13)).foregroundStyle(DS.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(DS.muted)
            }
            .padding(14)
            .background(DS.redSoft)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the SOS screen")
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent activity").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.ink)
                Spacer()
                Button("View all") { tab = .messages }.font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.blue)
            }
            Card(padding: 12) {
                if visibleMessages.isEmpty {
                    Text("Nothing yet. Messages and SOS alerts you send or receive will show up here.")
                        .font(.system(size: 14)).foregroundStyle(DS.muted).padding(.vertical, 8)
                } else {
                    ForEach(Array(visibleMessages.prefix(3).enumerated()), id: \.element.record.id) { i, info in
                        if i > 0 { Divider() }
                        Button { openMessage = info.record.id; tab = .messages } label: { MessageRow(info: info) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}


// Messages screen: filtered history, a detail sheet for each message and a compose sheet.
import SwiftUI
import DMeshCore
import DMeshUI
import DMeshPersistence

enum MessageFilter: String, CaseIterable, Identifiable {
    case all = "All", sos = "SOS", messages = "Messages", waiting = "Waiting", delivered = "Delivered"
    var id: String { rawValue }
}

private struct SheetID: Identifiable { let id: String }

struct MessagesScreen: View {
    @ObservedObject var vm: DMeshViewModel
    @Binding var openMessage: String?

    @State private var filter: MessageFilter = .all
    @State private var showCompose = false
    @State private var detail: SheetID?

    private var localId: String { vm.localNode.id }

    private var items: [MessageInfo] {
        vm.messages
            .filter { $0.packet.messageType == .sos || $0.packet.messageType == .message }
            .filter { r in
                switch filter {
                case .all: return true
                case .sos: return r.packet.messageType == .sos
                case .messages: return r.packet.messageType == .message
                case .waiting: return [.created, .queued, .forwarded].contains(r.status)
                case .delivered: return r.status == .delivered || r.status == .received
                }
            }
            .sorted { $0.createdDate > $1.createdDate }
            .map { MessageInfo(record: $0, localId: localId) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenTitle(title: "Messages") {
                IconButton(systemName: "square.and.pencil", label: "Write a message") { Haptics.tap(); showCompose = true }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MessageFilter.allCases) { f in
                        Button { Haptics.tap(); filter = f } label: {
                            Text(f.rawValue)
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 14).frame(height: 34)
                                .foregroundStyle(filter == f ? .white : DS.ink)
                                .background(filter == f ? DS.blue : DS.card)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }

            if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray").font(.system(size: 34)).foregroundStyle(DS.muted)
                    Text(filter == .all ? "No messages yet" : "Nothing under \(filter.rawValue)")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(DS.ink)
                    if filter == .all {
                        Button("Write a message") { showCompose = true }.font(.system(size: 15, weight: .semibold))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(items, id: \.record.id) { info in
                        Button { detail = SheetID(id: info.record.id) } label: { MessageRow(info: info) }
                            .buttonStyle(.plain)
                            .listRowBackground(DS.card)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .background(DS.bg.ignoresSafeArea())
        .sheet(isPresented: $showCompose) { ComposeSheet(vm: vm) }
        .sheet(item: $detail) { s in MessageDetailSheet(vm: vm, messageId: s.id) }
        .onAppear(perform: consumeOpenRequest)
        .onChange(of: openMessage) { _ in consumeOpenRequest() }
    }

    private func consumeOpenRequest() {
        guard let id = openMessage else { return }
        openMessage = nil
        filter = .all
        detail = SheetID(id: id)
    }
}

// MARK: - Detail

struct MessageDetailSheet: View {
    @ObservedObject var vm: DMeshViewModel
    let messageId: String
    @Environment(\.dismiss) private var dismiss

    private func routeTaken(_ rec: PersistedMessageRecord) -> String {
        if let n = vm.relaysUsed(for: rec.id) {
            return n == 0 ? "Direct" : "Through \(n) relay \(n == 1 ? "phone" : "phones")"
        }
        return rec.status == .delivered ? "Unknown (older relay)" : "Not delivered yet"
    }

    var body: some View {
        NavigationStack {
            Group {
                if let rec = vm.messages.first(where: { $0.id == messageId }) {
                    let info = MessageInfo(record: rec, localId: vm.localNode.id)
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(info.title, systemImage: info.icon).font(.system(size: 18, weight: .bold)).foregroundStyle(info.tint)
                                Text(info.body).font(.system(size: 16)).foregroundStyle(DS.ink).textSelection(.enabled)
                                StatusBadge(status: rec.status, outgoing: info.isOutgoing)
                            }
                            .padding(.vertical, 4)
                        }
                        Section("Delivery") {
                            KeyValueRow(key: "From", value: NodeLabel.name(rec.packet.sourceNode, localId: vm.localNode.id))
                            KeyValueRow(key: "To", value: NodeLabel.name(rec.packet.destinationNode, localId: vm.localNode.id))
                            if info.isOutgoing {
                                KeyValueRow(key: "Route taken", value: routeTaken(rec))
                            } else {
                                KeyValueRow(key: "Relays used", value: "\(rec.packet.hopCount)")
                            }
                            KeyValueRow(key: "Hops left (TTL)", value: "\(rec.packet.ttl)")
                            KeyValueRow(key: "Priority", value: rec.packet.priority.rawValue.capitalized)
                            KeyValueRow(key: "Created", value: rec.createdDate.clockTime)
                            KeyValueRow(key: "Last update", value: rec.updatedDate.relativeText)
                            if rec.retryCount > 0 { KeyValueRow(key: "Retries", value: "\(rec.retryCount)") }
                        }
                        if let loc = rec.packet.location {
                            Section("Location in packet") {
                                KeyValueRow(key: "Coordinates", value: String(format: "%.6f, %.6f", loc.latitude, loc.longitude), mono: true)
                                KeyValueRow(key: "Accuracy", value: "±\(Int(loc.accuracy.rounded())) m")
                            }
                        }
                        Section("Technical") {
                            KeyValueRow(key: "Message ID", value: rec.packet.messageId, mono: true)
                            KeyValueRow(key: "Type", value: rec.packet.messageType.rawValue)
                        }
                    }
                } else {
                    Text("This message is no longer stored on this phone.").foregroundStyle(DS.muted).padding()
                }
            }
            .navigationTitle("Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Compose

struct ComposeSheet: View {
    @ObservedObject var vm: DMeshViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var destination = "*"
    @State private var text = ""
    @FocusState private var focused: Bool

    private var destinations: [(String, String)] {
        var d = [("*", "Everyone nearby"), ("NODE-RESCUE", "Rescue station")]
        let known = Set(vm.connectedPeers.map(\.id)).union(vm.activeRoutes.keys).subtracting(["NODE-RESCUE", vm.localNode.id])
        d += known.sorted().map { ($0, "Phone \(NodeLabel.short($0))") }
        return d
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("To") {
                    Picker("Send to", selection: $destination) {
                        ForEach(destinations, id: \.0) { Text($0.1).tag($0.0) }
                    }
                }
                Section {
                    TextField("Message", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focused)
                } footer: {
                    Text(destination == "*"
                         ? "Reaches every phone in direct range."
                         : "Hops through other phones if needed. If there's no route yet, it waits and sends later.")
                }
            }
            .navigationTitle("New message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        if vm.sendText(text, to: destination) { Haptics.success(); dismiss() } else { Haptics.warning() }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}

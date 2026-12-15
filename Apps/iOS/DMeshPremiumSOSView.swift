// SOS screen: pick what's happening, how many people, optionally add details, then press and hold to send.
import SwiftUI
import DMeshCore
import DMeshUI
import DMeshPersistence

struct SOSScreen: View {
    @ObservedObject var vm: DMeshViewModel
    @Binding var tab: AppTab
    @Binding var openMessage: String?

    private let categories = ["Medical", "Trapped", "Fire", "Other"]
    private let holdSeconds: Double = 1.5

    @State private var category = "Medical"
    @State private var people = 1
    @State private var details = ""
    @State private var holdProgress: CGFloat = 0
    @FocusState private var detailsFocused: Bool

    private var localId: String { vm.localNode.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenTitle(title: "Emergency SOS", subtitle: "Your location travels inside the packet")

                Card {
                    SectionLabel(text: "What's happening")
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { c in
                            Button { Haptics.tap(); category = c } label: {
                                Text(c)
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .foregroundStyle(category == c ? .white : DS.ink)
                                    .background(category == c ? DS.red : DS.bg)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(category == c ? .isSelected : [])
                        }
                    }
                    Divider()
                    Stepper(value: $people, in: 1...50) {
                        HStack {
                            Text("People with you").font(.system(size: 15)).foregroundStyle(DS.ink)
                            Spacer()
                            Text("\(people)").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.ink)
                        }
                    }
                    Divider()
                    TextField("Add details (optional), e.g. leg injury, 3rd floor", text: $details, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.system(size: 15))
                        .focused($detailsFocused)
                        .submitLabel(.done)
                }

                locationStatus

                holdButton
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)

                routeCard

                if let sos = vm.activeOutgoingSOS { sentCard(sos) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .clipped() // keep content from sliding under the status bar
        .background(DS.bg.ignoresSafeArea())
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { detailsFocused = false } }
        }
    }

    // MARK: Pieces

    private var locationStatus: some View {
        Card(padding: 14) {
            HStack(spacing: 10) {
                Image(systemName: vm.lastKnownLocation == nil ? "location.slash" : "location.fill")
                    .foregroundStyle(vm.lastKnownLocation == nil ? DS.amber : DS.green)
                if let loc = vm.lastKnownLocation {
                    Text("GPS location attached (±\(Int(loc.accuracy)) m)").font(.system(size: 14)).foregroundStyle(DS.ink)
                    Spacer()
                } else {
                    Text("No GPS fix yet. The SOS will still send, without coordinates.")
                        .font(.system(size: 14)).foregroundStyle(DS.ink)
                    Spacer()
                    Button("Get location") { vm.refreshLocation() }.font(.system(size: 14, weight: .semibold))
                }
            }
        }
    }

    private var holdButton: some View {
        ZStack {
            Circle().fill(DS.red.opacity(0.12)).frame(width: 214, height: 214)
            Circle().fill(DS.red).frame(width: 184, height: 184)
                .shadow(color: DS.red.opacity(0.35), radius: 16, y: 8)
            Circle()
                .trim(from: 0, to: holdProgress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 168, height: 168)
            VStack(spacing: 4) {
                Text("SOS").font(.system(size: 44, weight: .black)).foregroundStyle(.white)
                Text(holdProgress > 0 ? "Keep holding…" : "Press and hold to send")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
            }
        }
        .contentShape(Circle())
        .onLongPressGesture(minimumDuration: holdSeconds, maximumDistance: 50) {
            send()
        } onPressingChanged: { pressing in
            if pressing {
                Haptics.tap()
                withAnimation(.linear(duration: holdSeconds)) { holdProgress = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { holdProgress = 0 }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Send SOS")
        .accessibilityHint("Press and hold for one and a half seconds")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { send() }
    }

    private var routeCard: some View {
        Card {
            SectionLabel(text: "Route to rescue")
            if let path = vm.routeToRescue {
                RouteStrip(path: [localId] + path, localId: localId)
                Text("\(path.count) \(path.count == 1 ? "hop" : "hops") to the rescue station")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(DS.green)
            } else {
                Text(vm.isMeshEnabled
                     ? "No route right now. Your SOS will wait on this phone and send as soon as a path appears."
                     : "Mesh networking is off, so the SOS will be queued. Turn it on in Nodes.")
                    .font(.system(size: 14)).foregroundStyle(DS.muted)
            }
        }
    }

    private func sentCard(_ rec: PersistedMessageRecord) -> some View {
        Card {
            HStack {
                Label("SOS in progress", systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(DS.red)
                Spacer()
                StatusBadge(status: rec.status, outgoing: true)
            }
            Text(MessageInfo(record: rec, localId: localId).body).font(.system(size: 14)).foregroundStyle(DS.ink)
            HStack(spacing: 10) {
                Button("Details") { openMessage = rec.id; tab = .messages }.buttonStyle(SecondaryButtonStyle())
                Button("Hide") { vm.dismissActiveSOS() }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    // MARK: Action

    private func send() {
        detailsFocused = false
        if vm.sendSOS(category: category, people: people, details: details) {
            Haptics.success()
            details = ""
        } else {
            Haptics.warning()
        }
        withAnimation(.easeOut(duration: 0.25)) { holdProgress = 0 }
    }
}

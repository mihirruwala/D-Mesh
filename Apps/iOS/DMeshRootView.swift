// Root: five tabs (Home, SOS, Location, Messages, Nodes), shared toast, and a steady refresh of mesh state.
import SwiftUI
import DMeshUI

enum AppTab: Hashable { case home, sos, location, messages, nodes }

struct DMeshRootView: View {
    @ObservedObject var viewModel: DMeshViewModel
    @State private var tab: AppTab = .home
    @State private var openMessage: String?
    @State private var toast: String?
    @Environment(\.scenePhase) private var scenePhase

    private let ticker = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $tab) {
            HomeScreen(vm: viewModel, tab: $tab, openMessage: $openMessage)
                .tabItem { Label("Home", systemImage: "house.fill") }.tag(AppTab.home)
            SOSScreen(vm: viewModel, tab: $tab, openMessage: $openMessage)
                .tabItem { Label("SOS", systemImage: "sos") }.tag(AppTab.sos)
            LocationScreen(vm: viewModel)
                .tabItem { Label("Location", systemImage: "location.fill") }.tag(AppTab.location)
            MessagesScreen(vm: viewModel, openMessage: $openMessage)
                .tabItem { Label("Messages", systemImage: "bubble.left.and.bubble.right.fill") }.tag(AppTab.messages)
                .badge(viewModel.emergencyQueue.count)
            NodesScreen(vm: viewModel)
                .tabItem { Label("Nodes", systemImage: "point.3.connected.trianglepath.dotted") }.tag(AppTab.nodes)
        }
        .tint(DS.blue)
        .overlay(alignment: .top) {
            if let toast {
                Toast(text: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation { self.toast = nil } }
            }
        }
        .onAppear {
            // Launch argument for screenshots/testing: -DMeshStartTab sos|location|messages|nodes
            switch UserDefaults.standard.string(forKey: "DMeshStartTab") {
            case "sos": tab = .sos
            case "location": tab = .location
            case "messages": tab = .messages
            case "nodes": tab = .nodes
            default: break
            }
            if !viewModel.isRunning && viewModel.isMeshEnabled { viewModel.start() }
            viewModel.refreshLocation()
        }
        .onReceive(ticker) { _ in
            if scenePhase == .active { viewModel.refreshData() }
        }
        .onChange(of: viewModel.notice) { text in
            guard let text else { return }
            viewModel.notice = nil
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = text }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                if toast == text { withAnimation { toast = nil } }
            }
        }
    }
}

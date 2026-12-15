import SwiftUI
import DMeshCore
import DMeshUI

@main
struct DMeshIOSApp: App {
    @StateObject private var viewModel: DMeshViewModel

    init() {
        let role: DMeshNodeType = .survivor
        let localNodeId = DMeshNode.loadOrCreatePersistentNodeId(for: role)
        let deviceName = UIDevice.current.name.isEmpty ? "iPhone (\(localNodeId))" : UIDevice.current.name
        _viewModel = StateObject(wrappedValue: DMeshViewModel(nodeId: localNodeId, displayName: deviceName, nodeType: role))
    }

    var body: some Scene {
        WindowGroup {
            DMeshRootView(viewModel: viewModel)
                .preferredColorScheme(.light)
        }
    }
}

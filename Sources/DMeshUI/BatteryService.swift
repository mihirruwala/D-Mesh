import Foundation
import Combine

#if canImport(UIKit)
import UIKit
#endif

public enum DMeshBatteryState: String, Sendable {
    case charging = "Charging"
    case onBattery = "On Battery"
    case unavailable = "Unavailable"
}

public struct BatteryInfo: Equatable, Sendable {
    public let level: Float? // 0.0 ... 1.0, nil if unavailable
    public let state: DMeshBatteryState
    
    public init(level: Float?, state: DMeshBatteryState) {
        self.level = level
        self.state = state
    }
    
    public var formattedPercentage: String {
        guard let level = level, level >= 0 else { return "Unavailable" }
        return "\(Int((level * 100).rounded()))%"
    }
    
    public var statusDescription: String {
        guard let level = level, level >= 0 else { return "Battery: Unavailable" }
        return "\(formattedPercentage) • \(state.rawValue)"
    }
}

public protocol BatteryProviderProtocol: AnyObject, Sendable {
    var currentBatteryInfo: BatteryInfo { get }
}

public final class BatteryService: ObservableObject, BatteryProviderProtocol, @unchecked Sendable {
    public static let shared = BatteryService()
    
    @Published public private(set) var batteryInfo: BatteryInfo
    
    public var currentBatteryInfo: BatteryInfo {
        batteryInfo
    }
    
    public var onBatteryUpdated: ((BatteryInfo) -> Void)?
    
    public init() {
        #if canImport(UIKit) && !os(watchOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let initialLevel = UIDevice.current.batteryLevel
        let initialInfo = BatteryService.resolveInfo(level: initialLevel, state: UIDevice.current.batteryState)
        self.batteryInfo = initialInfo
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(batteryLevelChanged),
            name: UIDevice.batteryLevelDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(batteryStateChanged),
            name: UIDevice.batteryStateDidChangeNotification,
            object: nil
        )
        #else
        self.batteryInfo = BatteryInfo(level: nil, state: .unavailable)
        #endif
    }
    
    deinit {
        #if canImport(UIKit) && !os(watchOS)
        NotificationCenter.default.removeObserver(self)
        #endif
    }
    
    #if canImport(UIKit) && !os(watchOS)
    @objc private func batteryLevelChanged() {
        updateBatteryState()
    }
    
    @objc private func batteryStateChanged() {
        updateBatteryState()
    }
    
    private func updateBatteryState() {
        let level = UIDevice.current.batteryLevel
        let state = UIDevice.current.batteryState
        let info = BatteryService.resolveInfo(level: level, state: state)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.batteryInfo = info
            self.onBatteryUpdated?(info)
        }
    }
    
    private static func resolveInfo(level: Float, state: UIDevice.BatteryState) -> BatteryInfo {
        if level < 0 {
            return BatteryInfo(level: nil, state: .unavailable)
        }
        let mappedState: DMeshBatteryState
        switch state {
        case .charging, .full:
            mappedState = .charging
        case .unplugged:
            mappedState = .onBattery
        case .unknown:
            mappedState = .unavailable
        @unknown default:
            mappedState = .unavailable
        }
        return BatteryInfo(level: level, state: mappedState)
    }
    #endif
    
    /// Testing support to simulate hardware updates in unit tests
    public func updateForTesting(level: Float?, state: DMeshBatteryState) {
        let info = BatteryInfo(level: level, state: state)
        self.batteryInfo = info
        self.onBatteryUpdated?(info)
    }
}

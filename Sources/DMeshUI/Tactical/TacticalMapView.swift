import SwiftUI
import DMeshCore

public struct TacticalMapView: View {
    @ObservedObject public var tacticalVM: TacticalMapViewModel
    
    public init(tacticalVM: TacticalMapViewModel) {
        self.tacticalVM = tacticalVM
    }
    
    public var body: some View {
        ZStack {
            DMeshTheme.bgPrimary
                .ignoresSafeArea()
            
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // MARK: 1. Header
                    headerBar
                    
                    // MARK: 2. Current Location Primary Card
                    currentLocationCard
                    
                    // MARK: 3. Nearby Landmarks Card
                    nearbyLandmarksCard
                    
                    // MARK: 4. Campus / Landmark Visual
                    campusVisualCard
                    
                    Spacer(minLength: 28)
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
        }
        .dmeshBackground()
        .onAppear {
            tacticalVM.refreshTacticalState()
            if let loc = tacticalVM.meshViewModel?.locationService.lastKnownLocation {
                tacticalVM.locationIntel.resolve(location: loc) { info in
                    tacticalVM.localResolvedLocation = info
                }
            }
        }
    }
    
    // MARK: - Header Bar
    private var headerBar: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(DMeshTheme.brandBlue)
                
                Text("Location")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DMeshTheme.textPrimary)
            }
            
            Spacer()
            
            Button {
                tacticalVM.refreshTacticalState()
                if let loc = tacticalVM.meshViewModel?.locationService.lastKnownLocation {
                    tacticalVM.locationIntel.resolve(location: loc) { info in
                        tacticalVM.localResolvedLocation = info
                    }
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(DMeshTheme.brandBlue)
                    .padding(8)
                    .background(DMeshTheme.brandBlueSoft)
                    .clipShape(Circle())
            }
        }
        .padding(.vertical, 4)
    }
    
    // MARK: - Current Location Card
    private var currentLocationCard: some View {
        let rawLoc = tacticalVM.meshViewModel?.locationService.lastKnownLocation
        let placeName = tacticalVM.localResolvedLocation?.primaryName ?? (rawLoc != nil ? "GPS Coordinates Acquired" : "Acquiring GPS Fix...")
        let placeSubtitle = tacticalVM.localResolvedLocation?.secondaryDetails ?? (rawLoc != nil ? "Awaiting reverse-geocoding" : "Location name unavailable offline")
        let isAcquired = rawLoc != nil
        
        return VStack(alignment: .leading, spacing: 14) {
            // Header row with Pin and Live pill
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DMeshTheme.brandBlue)
                    
                    Text("CURRENT LOCATION")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(DMeshTheme.textPrimary)
                }
                
                Spacer()
                
                DMeshPillBadge(
                    text: isAcquired ? "Live GPS" : "Searching",
                    icon: nil,
                    color: isAcquired ? DMeshTheme.green : DMeshTheme.orange,
                    backgroundColor: isAcquired ? DMeshTheme.greenSoft : DMeshTheme.orangeSoft
                )
            }
            
            // Primary verified location name
            VStack(alignment: .leading, spacing: 4) {
                Text(placeName)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(DMeshTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                
                Text(placeSubtitle)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(DMeshTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Divider()
                .background(DMeshTheme.borderLight.opacity(0.8))
            
            // Coordinates and accuracy
            if let loc = rawLoc {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "scope")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DMeshTheme.brandBlue)
                        
                        Text(String(format: "%.6f° N,  %.6f° E", loc.latitude, loc.longitude))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DMeshTheme.textPrimary)
                    }
                    
                    HStack(spacing: 8) {
                        Image(systemName: "location.north.circle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DMeshTheme.green)
                        
                        Text(String(format: "GPS Accuracy ±%.1f m", loc.accuracy))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DMeshTheme.textSecondary)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Connecting to device CoreLocation GPS satellites...")
                        .font(.system(size: 12))
                        .foregroundStyle(DMeshTheme.textSecondary)
                }
                .padding(.vertical, 4)
            }
        }
        .dmeshCard(padding: 16, cornerRadius: 20)
    }
    
    // MARK: - GPS Diagnostics Section
    private var nearbyLandmarksCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DMeshTheme.brandBlue)
                    
                    Text("GPS Diagnostics")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(DMeshTheme.textPrimary)
                }
                
                Spacer()
                
                #if os(iOS)
                let isAuth = tacticalVM.meshViewModel?.locationService.authorizationStatus == .authorizedWhenInUse ||
                             tacticalVM.meshViewModel?.locationService.authorizationStatus == .authorizedAlways
                #else
                let isAuth = tacticalVM.meshViewModel?.locationService.authorizationStatus == .authorizedAlways
                #endif
                DMeshPillBadge(
                    text: isAuth ? "Authorized" : "Check Permission",
                    icon: nil,
                    color: isAuth ? DMeshTheme.green : DMeshTheme.orange,
                    backgroundColor: isAuth ? DMeshTheme.greenSoft : DMeshTheme.orangeSoft
                )
            }
            
            let rawLoc = tacticalVM.meshViewModel?.locationService.lastKnownLocation
            VStack(spacing: 0) {
                diagnosticRow(
                    label: "Location Source",
                    value: "Apple CoreLocation (Device GPS)",
                    showDivider: true
                )
                
                diagnosticRow(
                    label: "Accuracy",
                    value: rawLoc != nil ? String(format: "±%.1f m", rawLoc!.accuracy) : "Pending fix",
                    showDivider: true
                )
                
                diagnosticRow(
                    label: "Last Updated",
                    value: rawLoc?.timestamp.formatted(date: .omitted, time: .standard) ?? "Waiting for update",
                    showDivider: true
                )
                
                diagnosticRow(
                    label: "Coordinates",
                    value: rawLoc != nil ? String(format: "%.6f, %.6f", rawLoc!.latitude, rawLoc!.longitude) : "Unavailable",
                    showDivider: false
                )
            }
        }
        .dmeshCard(padding: 16, cornerRadius: 20)
    }
    
    private func diagnosticRow(label: String, value: String, showDivider: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DMeshTheme.textSecondary)
                
                Spacer()
                
                Text(value)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DMeshTheme.textPrimary)
            }
            .padding(.vertical, 10)
            
            if showDivider {
                Divider()
                    .background(DMeshTheme.borderLight.opacity(0.6))
            }
        }
    }
    
    // MARK: - Disaster Operations Resilience Card
    private var campusVisualCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "network.badge.shield.half.filled")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DMeshTheme.brandBlue)
                
                Text("Disaster Operation Resilience")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(DMeshTheme.textPrimary)
            }
            
            Text("In disaster scenarios where cellular and Wi-Fi infrastructure collapses, GPS satellite triangulation operates entirely offline. Real WGS84 coordinates are directly embedded into every D-MESH SOS packet and routed over peer hops to rescue stations.")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(DMeshTheme.textSecondary)
                .lineSpacing(3)
        }
        .dmeshCard(padding: 16, cornerRadius: 20)
    }
}

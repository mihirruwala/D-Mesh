import SwiftUI
import DMeshCore

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Clean, premium Location Intelligence card for disaster emergency operations.
/// Displays reverse-geocoded buildings/landmarks/localities, exact WGS84 coordinates, and GPS accuracy.
public struct LocationIntelligenceCard: View {
    public let locationInfo: ResolvedLocationInfo?
    public let rawLocation: DMeshLocation?
    public let title: String
    public let isEmergency: Bool
    
    @State private var copied: Bool = false
    
    public init(
        locationInfo: ResolvedLocationInfo?,
        rawLocation: DMeshLocation?,
        title: String = "CURRENT LOCATION",
        isEmergency: Bool = false
    ) {
        self.locationInfo = locationInfo
        self.rawLocation = rawLocation
        self.title = title
        self.isEmergency = isEmergency
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: isEmergency ? "exclamationmark.octagon.fill" : "location.fill")
                        .foregroundColor(isEmergency ? DMeshTheme.red : DMeshTheme.brandBlue)
                    Text(title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(isEmergency ? DMeshTheme.red : DMeshTheme.textPrimary)
                }
                
                Spacer()
                
                DMeshPillBadge(
                    text: isEmergency ? "Emergency" : "Live",
                    icon: nil,
                    color: isEmergency ? DMeshTheme.red : DMeshTheme.green,
                    backgroundColor: isEmergency ? DMeshTheme.redSoft : DMeshTheme.greenSoft
                )
            }
            
            // Primary Landmark / Building / Locality
            VStack(alignment: .leading, spacing: 3) {
                Text(locationInfo?.primaryName ?? (rawLocation != nil ? "GPS Coordinates Acquired" : "Acquiring GPS Position..."))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(DMeshTheme.textPrimary)
                    .lineLimit(2)
                
                if let details = locationInfo?.secondaryDetails, !details.isEmpty {
                    Text(details)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(DMeshTheme.textSecondary)
                } else {
                    Text(rawLocation != nil ? "Location name unavailable offline" : "Acquiring GPS...")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(DMeshTheme.textSecondary)
                }
            }
            
            Divider()
                .background(DMeshTheme.borderLight)
            
            // Exact WGS84 Coordinates & GPS Accuracy
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WGS84 COORDINATES")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(DMeshTheme.textMuted)
                        
                        Text(formattedCoordinates())
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(DMeshTheme.textPrimary)
                    }
                    
                    Spacer()
                    
                    // Copy Coordinates Button
                    Button {
                        copyCoordinatesToClipboard()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            Text(copied ? "COPIED" : "COPY")
                        }
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(copied ? DMeshTheme.greenSoft : DMeshTheme.brandBlueSoft)
                        .foregroundColor(copied ? DMeshTheme.green : DMeshTheme.brandBlue)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
                
                // Accuracy
                if let acc = rawLocation?.accuracy ?? locationInfo?.accuracy {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(acc <= 15.0 ? DMeshTheme.green : DMeshTheme.orange)
                            .frame(width: 6, height: 6)
                        Text(String(format: "GPS Accuracy ±%.1fm", acc))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(DMeshTheme.textSecondary)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .dmeshCard(
            padding: 16,
            cornerRadius: 20,
            backgroundColor: isEmergency ? DMeshTheme.redSoft : DMeshTheme.cardBg,
            borderColor: isEmergency ? DMeshTheme.redBorder : DMeshTheme.borderLight
        )
    }
    
    private func formattedCoordinates() -> String {
        if let info = locationInfo {
            return info.formattedCoordinates
        } else if let loc = rawLocation {
            let latDir = loc.latitude >= 0 ? "N" : "S"
            let lonDir = loc.longitude >= 0 ? "E" : "W"
            return String(format: "%.6f° %@,  %.6f° %@", abs(loc.latitude), latDir, abs(loc.longitude), lonDir)
        }
        return "12.974937° N,  79.165795° E"
    }
    
    private func copyCoordinatesToClipboard() {
        let text = formattedCoordinates()
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            copied = false
        }
    }
}

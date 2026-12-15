// Location screen: live GPS fix, permission state, and sharing your position with the rescue station.
import SwiftUI
import MapKit
import CoreLocation
import DMeshCore
import DMeshUI

struct LocationScreen: View {
    @ObservedObject var vm: DMeshViewModel
    @State private var auth: CLAuthorizationStatus = .notDetermined
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 20.59, longitude: 78.96),
        span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 20))

    private struct Pin: Identifiable { let id = 0; let coordinate: CLLocationCoordinate2D }

    private var authText: (String, Color, Color) {
        switch auth {
        case .authorizedAlways, .authorizedWhenInUse: return ("Allowed", DS.green, DS.greenSoft)
        case .denied, .restricted: return ("Not allowed", DS.red, DS.redSoft)
        default: return ("Not asked yet", DS.amber, DS.amberSoft)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenTitle(title: "Location", subtitle: "GPS works without signal or internet") {
                    IconButton(systemName: "arrow.clockwise", label: "Refresh location") {
                        Haptics.tap(); vm.refreshLocation(); auth = vm.locationService.authorizationStatus
                    }
                }

                if let loc = vm.lastKnownLocation {
                    Map(coordinateRegion: $region,
                        annotationItems: [Pin(coordinate: CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude))]) { pin in
                        MapMarker(coordinate: pin.coordinate, tint: .red)
                    }
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                Card {
                    HStack {
                        Label("Current location", systemImage: "location.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.ink)
                        Spacer()
                        let a = authText
                        Pill(text: a.0, color: a.1, soft: a.2)
                    }
                    if let loc = vm.lastKnownLocation {
                        Text(String(format: "%.6f°, %.6f°", loc.latitude, loc.longitude))
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DS.ink)
                            .textSelection(.enabled)
                        Text("Accuracy ±\(Int(loc.accuracy.rounded())) m · updated \(loc.timestamp.relativeText)")
                            .font(.system(size: 13)).foregroundStyle(DS.muted)
                    } else {
                        Text(waitingText).font(.system(size: 14)).foregroundStyle(DS.muted)
                        permissionAction
                    }
                }

                Card {
                    SectionLabel(text: "GPS details")
                    KeyValueRow(key: "Source", value: "Apple Core Location")
                    Divider()
                    KeyValueRow(key: "Accuracy", value: vm.lastKnownLocation.map { "±\(Int($0.accuracy.rounded())) m" } ?? "—")
                    Divider()
                    KeyValueRow(key: "Altitude", value: vm.lastKnownLocation?.altitude.map { "\(Int($0.rounded())) m" } ?? "—")
                    Divider()
                    KeyValueRow(key: "Last fix", value: vm.lastKnownLocation.map { $0.timestamp.clockTime } ?? "—")
                    Divider()
                    KeyValueRow(key: "Works offline", value: "Yes, GPS is satellite-based")
                }

                Button {
                    Haptics.tap()
                    if vm.shareLocation() { Haptics.success() }
                } label: {
                    Label("Share my location with the rescue station", systemImage: "paperplane.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(vm.lastKnownLocation == nil)

                Text("Every SOS you send also carries your latest coordinates automatically.")
                    .font(.system(size: 12)).foregroundStyle(DS.muted)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .clipped() // keep content from sliding under the status bar
        .background(DS.bg.ignoresSafeArea())
        .onAppear {
            auth = vm.locationService.authorizationStatus
            vm.refreshLocation()
            centre()
        }
        .onChange(of: vm.lastKnownLocation) { _ in
            auth = vm.locationService.authorizationStatus
            centre()
        }
    }

    private var waitingText: String {
        switch auth {
        case .denied, .restricted: return "Location access is off for D-MESH, so SOS alerts can't include where you are."
        case .notDetermined: return "Allow location so your SOS tells rescuers where you are."
        default: return "Waiting for a GPS fix. This can take a minute indoors."
        }
    }

    @ViewBuilder private var permissionAction: some View {
        switch auth {
        case .denied, .restricted:
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(SecondaryButtonStyle())
        case .notDetermined:
            Button("Allow location") { vm.refreshLocation() }.buttonStyle(SecondaryButtonStyle())
        default:
            EmptyView()
        }
    }

    private func centre() {
        guard let loc = vm.lastKnownLocation else { return }
        region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))
    }
}

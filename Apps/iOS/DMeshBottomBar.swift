// Design system for the D-MESH iOS app: colours, cards, pills, buttons, toast and small helpers.
// (Kept in this file name so the Xcode project needs no changes.)
import SwiftUI
import UIKit
import DMeshCore

enum DS {
    static let blue = Color(hex: 0x2F6BFF)
    static let blueSoft = Color(hex: 0x2F6BFF, opacity: 0.10)
    static let red = Color(hex: 0xE5383B)
    static let redSoft = Color(hex: 0xE5383B, opacity: 0.10)
    static let green = Color(hex: 0x1E9E5A)
    static let greenSoft = Color(hex: 0x1E9E5A, opacity: 0.12)
    static let amber = Color(hex: 0xD98A00)
    static let amberSoft = Color(hex: 0xF0A020, opacity: 0.14)
    static let bg = Color(hex: 0xF2F4F9)
    static let card = Color.white
    static let ink = Color(hex: 0x0D1530)
    static let muted = Color(hex: 0x6B7590)
    static let line = Color(hex: 0xE3E7F0)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

// MARK: - Cards and layout

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: DS.ink.opacity(0.05), radius: 10, y: 3)
    }
}

struct ScreenTitle<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 28, weight: .bold)).foregroundStyle(DS.ink)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(DS.muted) }
            }
            Spacer()
            trailing
        }
        .padding(.top, 8)
    }
}

extension ScreenTitle where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(DS.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

struct Pill: View {
    let text: String
    var color: Color = DS.blue
    var soft: Color = DS.blueSoft
    var dot = true
    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text).font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(soft)
        .clipShape(Capsule())
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = DS.blue
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(.white)
            .background(isEnabled ? color : DS.muted.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(isEnabled ? DS.blue : DS.muted)
            .background(DS.blueSoft)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.blue)
                .frame(width: 40, height: 40)
                .background(DS.blueSoft)
                .clipShape(Circle())
        }
        .accessibilityLabel(label)
    }
}

// MARK: - Toast

struct Toast: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(DS.ink.opacity(0.92))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.horizontal, 24)
    }
}

// MARK: - Helpers

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

enum NodeLabel {
    /// Human label for a node ID: "You", "Rescue station", or the short code (e.g. "B92C").
    static func name(_ id: String, localId: String) -> String {
        if id == localId { return "You" }
        if id == "NODE-RESCUE" { return "Rescue station" }
        if id == "*" { return "Everyone nearby" }
        return short(id)
    }
    static func short(_ id: String) -> String {
        id.hasPrefix("NODE-") ? String(id.dropFirst(5)) : id
    }
}

extension Date {
    var clockTime: String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(self) ? "HH:mm" : "d MMM, HH:mm"
        return f.string(from: self)
    }
    var relativeText: String {
        let s = Int(Date().timeIntervalSince(self))
        if s < 5 { return "just now" }
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        return clockTime
    }
}

// Message presentation: titles, icons, status badges and the list row.
import SwiftUI
import DMeshCore
import DMeshPersistence

struct MessageInfo {
    let record: PersistedMessageRecord
    let localId: String

    var packet: DMeshPacket { record.packet }
    var isOutgoing: Bool { packet.sourceNode == localId }
    var isLocationShare: Bool { packet.payload.hasPrefix("[LOCATION]") }
    var isTrial: Bool { packet.payload.hasPrefix("[TRIAL") }

    /// "[MEDICAL] 2 people. Leg injury" -> ("Medical", "2 people. Leg injury")
    private var split: (tag: String?, body: String) {
        let p = packet.payload
        guard p.hasPrefix("["), let close = p.firstIndex(of: "]") else { return (nil, p) }
        let tag = String(p[p.index(after: p.startIndex)..<close])
        let body = p[p.index(after: close)...].trimmingCharacters(in: .whitespaces)
        return (tag, body)
    }

    var title: String {
        if packet.messageType == .sos {
            let tag = split.tag.map { $0.capitalized } ?? "Emergency"
            return "SOS · \(tag)"
        }
        if isLocationShare { return "Location shared" }
        if isTrial { return "Field trial" + (split.tag.map { " · " + $0.replacingOccurrences(of: "TRIAL ", with: "") } ?? "") }
        return isOutgoing ? "Message sent" : "Message"
    }

    var body: String {
        if isLocationShare, let loc = packet.location {
            return String(format: "%.5f, %.5f (±%.0f m)", loc.latitude, loc.longitude, loc.accuracy)
        }
        let b = split.body
        return b.isEmpty ? packet.payload : b
    }

    var route: String {
        let from = NodeLabel.name(packet.sourceNode, localId: localId)
        let to = NodeLabel.name(packet.destinationNode, localId: localId)
        return "\(from) → \(to)"
    }

    var icon: String {
        if packet.messageType == .sos { return "sos" }
        if isLocationShare { return "location.fill" }
        if isTrial { return "stopwatch" }
        return isOutgoing ? "paperplane.fill" : "bubble.left.fill"
    }

    var tint: Color {
        if packet.messageType == .sos { return DS.red }
        if isLocationShare { return DS.green }
        return DS.blue
    }
}

struct StatusBadge: View {
    let status: DMeshDeliveryStatus
    let outgoing: Bool
    var body: some View {
        let (text, color, soft) = Self.style(status, outgoing: outgoing)
        return Pill(text: text, color: color, soft: soft, dot: false)
    }

    static func style(_ s: DMeshDeliveryStatus, outgoing: Bool) -> (String, Color, Color) {
        switch s {
        case .delivered: return ("Delivered", DS.green, DS.greenSoft)
        case .received: return (outgoing ? "Received" : "Received", DS.green, DS.greenSoft)
        case .forwarded: return ("Sent · awaiting ACK", DS.blue, DS.blueSoft)
        case .created: return ("Sending", DS.blue, DS.blueSoft)
        case .queued: return ("Waiting for route", DS.amber, DS.amberSoft)
        case .failed: return ("Failed", DS.red, DS.redSoft)
        case .expired: return ("Expired", DS.red, DS.redSoft)
        }
    }
}

struct MessageRow: View {
    let info: MessageInfo
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: info.icon)
                .font(.system(size: info.icon == "sos" ? 13 : 15, weight: .bold))
                .foregroundStyle(info.tint)
                .frame(width: 38, height: 38)
                .background(info.tint.opacity(0.12))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(info.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.ink)
                    Spacer()
                    Text(info.record.createdDate.clockTime).font(.system(size: 12)).foregroundStyle(DS.muted)
                }
                Text(info.route).font(.system(size: 12, design: .monospaced)).foregroundStyle(DS.muted)
                Text(info.body).font(.system(size: 14)).foregroundStyle(DS.ink.opacity(0.8)).lineLimit(2)
                StatusBadge(status: info.record.status, outgoing: info.isOutgoing).padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

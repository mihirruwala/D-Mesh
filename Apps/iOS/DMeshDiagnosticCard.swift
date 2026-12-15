// Network visuals: the route strip (You → relays → Rescue) and the mesh graph on the Nodes screen.
import SwiftUI
import DMeshCore

/// Horizontal route from this phone to the rescue station.
struct RouteStrip: View {
    /// Full path including this phone, e.g. ["NODE-A1B2", "NODE-B92C", "NODE-RESCUE"].
    let path: [String]
    let localId: String

    var body: some View {
        GeometryReader { geo in
            let n = max(path.count, 1)
            let inset: CGFloat = 26
            let gap = n > 1 ? (geo.size.width - inset * 2) / CGFloat(n - 1) : 0
            ZStack(alignment: .topLeading) {
                if n > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: inset, y: 18))
                        p.addLine(to: CGPoint(x: inset + gap * CGFloat(n - 1), y: 18))
                    }
                    .stroke(DS.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 6]))
                }
                ForEach(Array(path.enumerated()), id: \.offset) { i, id in
                    let isMe = id == localId
                    let isRescue = id == "NODE-RESCUE"
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().fill(isRescue ? DS.red : (isMe ? DS.blue : Color.white))
                            Circle().stroke(isRescue || isMe ? Color.white : DS.blue, lineWidth: 2.5)
                            if isRescue {
                                Image(systemName: "cross.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                        .frame(width: isRescue ? 30 : 26, height: isRescue ? 30 : 26)
                        Text(isMe ? "You" : (isRescue ? "Rescue" : NodeLabel.short(id)))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.ink)
                            .fixedSize()
                    }
                    .position(x: inset + gap * CGFloat(i), y: 30)
                }
            }
        }
        .frame(height: 62)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(path.count > 1
            ? "Route: " + path.map { NodeLabel.name($0, localId: localId) }.joined(separator: ", then ")
            : "No route")
    }
}

/// Mesh graph: this phone in the centre, direct neighbours on an inner ring, nodes reachable through them outside.
struct MeshGraph: View {
    let localId: String
    let directPeers: [String]
    /// destination -> path (excluding this phone), as returned by the routing engine.
    let routes: [String: [String]]

    private struct Placed { let id: String; let point: CGPoint }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r1 = min(size.width, size.height) * 0.28
            let r2 = min(size.width, size.height) * 0.44
            let placed = layout(center: c, r1: r1, r2: r2)
            let pos = Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0.point) })

            ZStack {
                ForEach(edges(), id: \.self) { e in
                    if let a = pos[e[0]], let b = pos[e[1]] {
                        Path { p in p.move(to: a); p.addLine(to: b) }
                            .stroke(DS.blue.opacity(0.55), lineWidth: 2)
                    }
                }
                ForEach(placed, id: \.id) { node in
                    let isMe = node.id == localId
                    let isRescue = node.id == "NODE-RESCUE"
                    VStack(spacing: 4) {
                        Circle()
                            .fill(isRescue ? DS.red : (isMe ? DS.blue : .white))
                            .overlay(Circle().stroke(isMe || isRescue ? .white : DS.blue, lineWidth: 2.5))
                            .frame(width: isMe ? 26 : 22, height: isMe ? 26 : 22)
                            .shadow(color: DS.ink.opacity(0.12), radius: 3, y: 1)
                        Text(isMe ? "You" : (isRescue ? "Rescue" : NodeLabel.short(node.id)))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.ink)
                            .fixedSize()
                    }
                    .position(node.point)
                }
            }
        }
        .frame(height: 230)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(directPeers.count) phones in direct range, \(max(0, routes.count - directPeers.count)) more reachable through them")
    }

    private func edges() -> [[String]] {
        var set = Set<[String]>()
        for peer in directPeers { set.insert([localId, peer]) }
        for (_, path) in routes {
            var prev = localId
            for hop in path {
                let e = [prev, hop].sorted()
                set.insert(e)
                prev = hop
            }
        }
        return Array(set)
    }

    private func layout(center c: CGPoint, r1: CGFloat, r2: CGFloat) -> [Placed] {
        var out = [Placed(id: localId, point: c)]
        let direct = Array(Set(directPeers + routes.values.compactMap { $0.first })).sorted()
        var angleOf: [String: Double] = [:]
        for (i, id) in direct.enumerated() {
            let a = Double(i) / Double(max(direct.count, 1)) * 2 * .pi - .pi / 2
            angleOf[id] = a
            out.append(Placed(id: id, point: CGPoint(x: c.x + r1 * cos(a), y: c.y + r1 * sin(a))))
        }
        let far = Set(routes.values.flatMap { $0 }).subtracting(direct).subtracting([localId]).sorted()
        var used: [String: Int] = [:]
        for id in far {
            let via = routes[id]?.first ?? ""
            let base = angleOf[via] ?? 0
            let k = used[via, default: 0]; used[via] = k + 1
            let a = base + Double(k) * 0.45 - 0.2
            out.append(Placed(id: id, point: CGPoint(x: c.x + r2 * cos(a), y: c.y + r2 * sin(a))))
        }
        return out
    }
}

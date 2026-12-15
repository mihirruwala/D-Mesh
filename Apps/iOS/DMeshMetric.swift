// Small reusable tiles used on the Home screen.
import SwiftUI

struct StatTile: View {
    let icon: String
    let label: String
    let value: String
    var tint: Color = DS.blue
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(label).font(.system(size: 12)).foregroundStyle(DS.muted)
            Text(value).font(.system(size: 17, weight: .bold)).foregroundStyle(DS.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: DS.ink.opacity(0.05), radius: 8, y: 2)
        .accessibilityElement(children: .combine)
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var mono = false
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).font(.system(size: 14)).foregroundStyle(DS.muted)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 14, weight: .medium))
                .foregroundStyle(DS.ink)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

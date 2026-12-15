import SwiftUI

// MARK: - D-MESH Commercial iOS Design System & Theme

public struct DMeshTheme {
    // MARK: - Semantic Colors
    public static let bgPrimary = Color(red: 0.973, green: 0.980, blue: 0.988) // #F8FAFC
    public static let bgBlueTint = Color(red: 0.933, green: 0.965, blue: 1.0)   // #EEF6FF
    public static let cardBg = Color.white
    
    // Brand & Semantic
    public static let brandBlue = Color(red: 0.145, green: 0.388, blue: 0.922)      // #2563EB
    public static let brandBlueSoft = Color(red: 0.933, green: 0.965, blue: 1.0)  // #EEF6FF
    public static let brandBlueBorder = Color(red: 0.749, green: 0.855, blue: 0.988) // #BFDBFE
    
    public static let green = Color(red: 0.063, green: 0.725, blue: 0.506)          // #10B981
    public static let greenSoft = Color(red: 0.925, green: 0.984, blue: 0.953)      // #ECFDF5
    public static let greenBorder = Color(red: 0.655, green: 0.925, blue: 0.796)    // #A7F3D0
    
    public static let red = Color(red: 0.937, green: 0.267, blue: 0.267)            // #EF4444
    public static let redSoft = Color(red: 0.996, green: 0.937, blue: 0.937)        // #FEF2F2
    public static let redBorder = Color(red: 0.996, green: 0.796, blue: 0.796)      // #FECACA
    
    public static let orange = Color(red: 0.961, green: 0.620, blue: 0.043)         // #F59E0B
    public static let orangeSoft = Color(red: 0.996, green: 0.965, blue: 0.910)     // #FFFBEB
    public static let orangeBorder = Color(red: 0.992, green: 0.882, blue: 0.686)   // #FDE68A
    
    public static let purple = Color(red: 0.388, green: 0.400, blue: 0.945)         // #6366F1
    public static let purpleSoft = Color(red: 0.937, green: 0.941, blue: 0.996)     // #EEF2FF
    
    // Neutrals & Typography
    public static let textPrimary = Color(red: 0.059, green: 0.090, blue: 0.165)    // #0F172A
    public static let textSecondary = Color(red: 0.392, green: 0.455, blue: 0.545)  // #64748B
    public static let textMuted = Color(red: 0.580, green: 0.639, blue: 0.722)      // #94A3B8
    public static let borderLight = Color(red: 0.898, green: 0.918, blue: 0.941)    // #E2E8F0
    public static let shadowColor = Color.black.opacity(0.04)

    // Hero Card (Light Soft Blue Container as shown in reference)
    public static let heroBgLight = Color(red: 0.914, green: 0.953, blue: 0.996)     // Soft light blue #E9F3FE
    public static let heroBorderLight = Color(red: 0.796, green: 0.882, blue: 0.984) // #CBE1FB
}

// MARK: - Reusable Card Modifier
public struct DMeshCardModifier: ViewModifier {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 20
    var backgroundColor: Color = DMeshTheme.cardBg
    var borderColor: Color = DMeshTheme.borderLight.opacity(0.7)
    
    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(backgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .shadow(color: DMeshTheme.shadowColor, radius: 10, x: 0, y: 4)
    }
}

public extension View {
    func dmeshCard(
        padding: CGFloat = 16,
        cornerRadius: CGFloat = 20,
        backgroundColor: Color = DMeshTheme.cardBg,
        borderColor: Color = DMeshTheme.borderLight.opacity(0.7)
    ) -> some View {
        modifier(DMeshCardModifier(
            padding: padding,
            cornerRadius: cornerRadius,
            backgroundColor: backgroundColor,
            borderColor: borderColor
        ))
    }
    
    func dmeshBackground() -> some View {
        self.background(
            LinearGradient(
                colors: [
                    DMeshTheme.bgBlueTint.opacity(0.5),
                    DMeshTheme.bgPrimary,
                    Color(red: 0.965, green: 0.975, blue: 0.985)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }
}

// MARK: - Reusable Badge Component
public struct DMeshPillBadge: View {
    let text: String
    let icon: String?
    let color: Color
    let backgroundColor: Color
    
    public init(
        text: String,
        icon: String? = nil,
        color: Color = DMeshTheme.brandBlue,
        backgroundColor: Color = DMeshTheme.brandBlueSoft
    ) {
        self.text = text
        self.icon = icon
        self.color = color
        self.backgroundColor = backgroundColor
    }
    
    public var body: some View {
        HStack(spacing: 4) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundColor(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(backgroundColor)
        .clipShape(Capsule())
    }
}

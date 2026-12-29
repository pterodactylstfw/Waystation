import SwiftUI

// MARK: - Liquid Glass Design System (macOS 26/27)
/// Futuristic frosted glass materials, specular rim highlights, and ambient luminance.

public enum LiquidGlassIntensity: Sendable {
    case subtle
    case standard
    case prominent
    case interactive
}

public struct LiquidGlassModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let intensity: LiquidGlassIntensity
    public let tintColor: Color?

    public init(cornerRadius: CGFloat = 16, intensity: LiquidGlassIntensity = .standard, tintColor: Color? = nil) {
        self.cornerRadius = cornerRadius
        self.intensity = intensity
        self.tintColor = tintColor
    }

    public func body(content: Content) -> some View {
        content.glassSurface(
            in: .rect(cornerRadius: cornerRadius, style: .continuous),
            tint: tintColor?.opacity(intensity == .prominent ? 0.22 : 0.12),
            interactive: intensity == .interactive
        )
    }
}

public struct LiquidAmbientBackground: View {
    public init() {}

    public var body: some View {
        ZStack {
            // Base window tint
            Color(nsColor: .windowBackgroundColor)

            // Deep chromatic orbs that subtly illuminate through the frosted glass
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.blue.opacity(0.12), Color.clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: geo.size.width * 0.4
                            )
                        )
                        .frame(width: geo.size.width * 0.7)
                        .offset(x: -geo.size.width * 0.2, y: -geo.size.height * 0.2)
                        .blur(radius: 50)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.purple.opacity(0.08), Color.clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: geo.size.width * 0.4
                            )
                        )
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: geo.size.width * 0.3, y: geo.size.height * 0.1)
                        .blur(radius: 60)
                }
            }
        }
        .ignoresSafeArea()
    }
}

public extension View {
    /// Native Liquid Glass on macOS 26+ (refraction, rim and shadow come from the system), a frosted material before that.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(tint ?? .clear, in: shape).background(.regularMaterial, in: shape)
        }
    }

    /// Glass button style on macOS 26+, the standard bordered styles before that.
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    func liquidGlass(
        cornerRadius: CGFloat = 16,
        intensity: LiquidGlassIntensity = .standard,
        tintColor: Color? = nil
    ) -> some View {
        self.modifier(LiquidGlassModifier(cornerRadius: cornerRadius, intensity: intensity, tintColor: tintColor))
    }
}

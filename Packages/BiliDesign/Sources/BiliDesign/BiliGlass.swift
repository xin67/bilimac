import SwiftUI

public enum BiliGlassVariant: Sendable, Equatable {
    case regular
    case clear
    case identity
}

public enum BiliGlassTransitionStyle: Sendable, Equatable {
    case matchedGeometry
    case materialize
    case identity
}

public enum BiliScrollEdgeStyle: Sendable, Equatable {
    case automatic
    case soft
    case hard
}

public enum BiliToolbarSpacerSizing: Sendable, Equatable {
    case fixed
    case flexible
}

private struct BiliGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let variant: BiliGlassVariant
    let shape: S
    let interactive: Bool
    let tint: Color?
    let dimming: Double

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @ViewBuilder
    func body(content: Content) -> some View {
        let highContrast = colorSchemeContrast == .increased
        if variant == .identity {
            content.glassEffect(.identity, in: shape)
        } else if reduceTransparency {
            switch variant {
            case .regular:
                content
                    .background(.background, in: shape)
                    .overlay {
                        shape
                            .strokeBorder(
                                highContrast ? BiliPalette.highContrastBorder : BiliPalette.hairlineHover,
                                lineWidth: highContrast ? 1.0 : 0.75
                            )
                            .allowsHitTesting(false)
                    }
            case .clear:
                content
                    .background(Color.black.opacity(0.84), in: shape)
                    .overlay {
                        shape
                            .strokeBorder(.white.opacity(highContrast ? 0.5 : 0.24), lineWidth: highContrast ? 1.0 : 0.75)
                            .allowsHitTesting(false)
                    }
            case .identity:
                content.glassEffect(.identity, in: shape)
            }
        } else {
            switch variant {
            case .regular:
                content
                    .glassEffect(
                        .regular.tint(tint).interactive(interactive),
                        in: shape
                    )
                    .overlay {
                        if highContrast {
                            shape
                                .strokeBorder(BiliPalette.highContrastBorder, lineWidth: 1.0)
                                .allowsHitTesting(false)
                        }
                    }
            case .clear:
                content
                    .background {
                        if dimming > 0 {
                            shape.fill(Color.black.opacity(dimming))
                        }
                    }
                    .glassEffect(
                        .clear.tint(tint).interactive(interactive),
                        in: shape
                    )
                    .overlay {
                        if highContrast {
                            shape
                                .strokeBorder(.white.opacity(0.45), lineWidth: 1.0)
                                .allowsHitTesting(false)
                        }
                    }
            case .identity:
                content.glassEffect(.identity, in: shape)
            }
        }
    }
}

private struct BiliActiveWindowOpacityModifier: ViewModifier {
    let inactiveOpacity: Double
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content
            .opacity(appearsActive ? 1.0 : inactiveOpacity)
            .animation(.easeOut(duration: 0.16), value: appearsActive)
    }
}

private struct BiliGlassTransitionModifier: ViewModifier {
    let style: BiliGlassTransitionStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content.glassEffectTransition(.identity)
        } else {
            switch style {
            case .matchedGeometry:
                content.glassEffectTransition(.matchedGeometry)
            case .materialize:
                content.glassEffectTransition(.materialize)
            case .identity:
                content.glassEffectTransition(.identity)
            }
        }
    }
}

/// Native macOS 26+ `GlassEffectContainer` wrapper.
public struct BiliGlassGroup<Content: View>: View {
    public let spacing: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        GlassEffectContainer(spacing: spacing, content: content)
    }
}

/// Native macOS 26+ `ToolbarSpacer` wrapper for distinct Liquid Glass clusters.
public struct BiliToolbarSpacer: ToolbarContent {
    public let sizing: BiliToolbarSpacerSizing

    public init(_ sizing: BiliToolbarSpacerSizing = .fixed) {
        self.sizing = sizing
    }

    @ToolbarContentBuilder
    public var body: some ToolbarContent {
        switch sizing {
        case .fixed:
            ToolbarSpacer(.fixed)
        case .flexible:
            ToolbarSpacer(.flexible)
        }
    }
}

public extension View {
    /// Applies Liquid Glass surface treatment for floating controls and overlays only.
    /// Never apply to scrollable content cards or nest inside another Liquid Glass surface.
    func biliGlass<S: InsettableShape>(
        _ variant: BiliGlassVariant = .regular,
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil,
        dimming: Double = 0
    ) -> some View {
        modifier(
            BiliGlassSurfaceModifier(
                variant: variant,
                shape: shape,
                interactive: interactive,
                tint: tint,
                dimming: dimming
            )
        )
    }

    func biliGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        glassEffectID(id, in: namespace)
    }

    func biliGlassUnion<ID: Hashable & Sendable>(id: ID, namespace: Namespace.ID) -> some View {
        glassEffectUnion(id: id, namespace: namespace)
    }

    func biliGlassTransition(_ style: BiliGlassTransitionStyle) -> some View {
        modifier(BiliGlassTransitionModifier(style: style))
    }

    @ViewBuilder
    func biliScrollEdgeEffect(_ style: BiliScrollEdgeStyle = .soft, for edges: Edge.Set = .all) -> some View {
        switch style {
        case .automatic:
            scrollEdgeEffectStyle(.automatic, for: edges)
        case .soft:
            scrollEdgeEffectStyle(.soft, for: edges)
        case .hard:
            scrollEdgeEffectStyle(.hard, for: edges)
        }
    }

    func biliScrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
        scrollEdgeEffectHidden(hidden, for: edges)
    }

    func biliSafeAreaBar<BarContent: View>(
        edge: VerticalEdge,
        alignment: HorizontalAlignment = .center,
        spacing: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> BarContent
    ) -> some View {
        safeAreaBar(edge: edge, alignment: alignment, spacing: spacing, content: content)
    }

    func biliBackgroundExtension() -> some View {
        backgroundExtensionEffect()
    }

    func biliConcentricClip(fallbackRadius: CGFloat = BiliRadius.cardInner) -> some View {
        clipShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(fallbackRadius)), isUniform: true))
    }

    @ViewBuilder
    func biliGlassButton(prominent: Bool = false) -> some View {
        if prominent {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.glass)
        }
    }

    func biliActiveWindowOpacity(_ inactiveOpacity: Double = 0.55) -> some View {
        modifier(BiliActiveWindowOpacityModifier(inactiveOpacity: inactiveOpacity))
    }
}

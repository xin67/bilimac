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
            if #available(macOS 26, *) {
                content.glassEffect(.identity, in: shape)
            } else {
                content
            }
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
                content
            }
        } else if #available(macOS 26, *) {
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
        } else {
            switch variant {
            case .regular:
                if let tint {
                    content
                        .background(
                            shape.fill(.regularMaterial)
                                .overlay(shape.fill(tint.opacity(0.14)))
                        )
                        .overlay {
                            if highContrast {
                                shape
                                    .strokeBorder(BiliPalette.highContrastBorder, lineWidth: 1.0)
                                    .allowsHitTesting(false)
                            }
                        }
                } else {
                    content
                        .background(.regularMaterial, in: shape)
                        .overlay {
                            if highContrast {
                                shape
                                    .strokeBorder(BiliPalette.highContrastBorder, lineWidth: 1.0)
                                    .allowsHitTesting(false)
                            }
                        }
                }
            case .clear:
                content.background {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(Color.black.opacity(max(dimming, 0.24))))
                        .overlay(shape.strokeBorder(.white.opacity(highContrast ? 0.48 : 0.22), lineWidth: highContrast ? 1.0 : 0.6))
                }
            case .identity:
                content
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

private struct BiliGlassIDModifier<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

private struct BiliGlassUnionModifier<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffectUnion(id: id, namespace: namespace)
        } else {
            content
        }
    }
}

private struct BiliGlassTransitionModifier: ViewModifier {
    let style: BiliGlassTransitionStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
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
        } else {
            content
        }
    }
}

private struct BiliScrollEdgeEffectModifier: ViewModifier {
    let style: BiliScrollEdgeStyle
    let edges: Edge.Set

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            switch style {
            case .automatic:
                content.scrollEdgeEffectStyle(.automatic, for: edges)
            case .soft:
                content.scrollEdgeEffectStyle(.soft, for: edges)
            case .hard:
                content.scrollEdgeEffectStyle(.hard, for: edges)
            }
        } else {
            content
        }
    }
}

private struct BiliScrollEdgeEffectHiddenModifier: ViewModifier {
    let hidden: Bool
    let edges: Edge.Set

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.scrollEdgeEffectHidden(hidden, for: edges)
        } else {
            content
        }
    }
}

private struct BiliBackgroundExtensionModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.backgroundExtensionEffect()
        } else {
            content
        }
    }
}

private struct BiliConcentricClipModifier: ViewModifier {
    let fallbackRadius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.clipShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(fallbackRadius)), isUniform: true))
        } else {
            content.clipShape(RoundedRectangle(cornerRadius: fallbackRadius, style: .continuous))
        }
    }
}

private struct BiliSafeAreaBarModifier<BarContent: View>: ViewModifier {
    let edge: VerticalEdge
    let alignment: HorizontalAlignment
    let spacing: CGFloat?
    let barContent: () -> BarContent

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.safeAreaBar(edge: edge, alignment: alignment, spacing: spacing, content: barContent)
        } else {
            content.safeAreaInset(edge: edge, alignment: alignment, spacing: spacing, content: barContent)
        }
    }
}

/// Cross-version wrapper for macOS 26+ `GlassEffectContainer`.
public struct BiliGlassGroup<Content: View>: View {
    public let spacing: CGFloat
    private let content: () -> Content

    public init(spacing: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    @ViewBuilder
    public var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

/// Cross-version toolbar spacer that uses macOS 26+ `ToolbarSpacer` to create distinct Liquid Glass clusters.
public struct BiliToolbarSpacer: ToolbarContent {
    public let sizing: BiliToolbarSpacerSizing

    public init(_ sizing: BiliToolbarSpacerSizing = .fixed) {
        self.sizing = sizing
    }

    @ToolbarContentBuilder
    public var body: some ToolbarContent {
        if #available(macOS 26, *) {
            switch sizing {
            case .fixed:
                ToolbarSpacer(.fixed)
            case .flexible:
                ToolbarSpacer(.flexible)
            }
        } else {
            ToolbarItem(placement: .automatic) {
                EmptyView()
            }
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
        modifier(BiliGlassIDModifier(id: id, namespace: namespace))
    }

    func biliGlassUnion<ID: Hashable & Sendable>(id: ID, namespace: Namespace.ID) -> some View {
        modifier(BiliGlassUnionModifier(id: id, namespace: namespace))
    }

    func biliGlassTransition(_ style: BiliGlassTransitionStyle) -> some View {
        modifier(BiliGlassTransitionModifier(style: style))
    }

    func biliScrollEdgeEffect(_ style: BiliScrollEdgeStyle = .soft, for edges: Edge.Set = .all) -> some View {
        modifier(BiliScrollEdgeEffectModifier(style: style, edges: edges))
    }

    func biliScrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
        modifier(BiliScrollEdgeEffectHiddenModifier(hidden: hidden, edges: edges))
    }

    func biliSafeAreaBar<BarContent: View>(
        edge: VerticalEdge,
        alignment: HorizontalAlignment = .center,
        spacing: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> BarContent
    ) -> some View {
        modifier(BiliSafeAreaBarModifier(edge: edge, alignment: alignment, spacing: spacing, barContent: content))
    }

    func biliBackgroundExtension() -> some View {
        modifier(BiliBackgroundExtensionModifier())
    }

    func biliConcentricClip(fallbackRadius: CGFloat = BiliRadius.cardInner) -> some View {
        modifier(BiliConcentricClipModifier(fallbackRadius: fallbackRadius))
    }

    @ViewBuilder
    func biliGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else {
            if prominent {
                buttonStyle(.borderedProminent)
            } else {
                buttonStyle(.bordered)
            }
        }
    }

    func biliActiveWindowOpacity(_ inactiveOpacity: Double = 0.55) -> some View {
        modifier(BiliActiveWindowOpacityModifier(inactiveOpacity: inactiveOpacity))
    }
}

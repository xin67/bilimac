import AppKit
import Observation
import SwiftUI

/// Brand & semantic color tokens aligned with macOS 26/27 Liquid Glass HIG and LiLite neutral tones.
public enum BiliPalette {
    /// Primary brand accent — reserve for primary CTAs, active states, and VIP badges.
    public static let biliPink = Color(red: 0.984, green: 0.447, blue: 0.600)
    public static let biliPinkSoft = Color(red: 0.984, green: 0.447, blue: 0.600).opacity(0.14)
    /// Warm orange accent for followed/reason badges and featured highlights.
    public static let warmAccent = Color(red: 0.98, green: 0.42, blue: 0.27)
    public static let warmAccentSoft = Color(red: 0.98, green: 0.42, blue: 0.27).opacity(0.14)

    public static let hairline = Color.primary.opacity(0.08)
    public static let hairlineHover = Color.primary.opacity(0.15)
    public static let highContrastBorder = Color.primary.opacity(0.38)
    public static let subtleFill = Color.primary.opacity(0.045)
    public static let subtleFillHover = Color.primary.opacity(0.085)

    /// Adaptive neutral surface & typography tones (day / night).
    public static let ga1 = adaptiveColor(light: 0xF6F7F8, dark: 0x1E2022)
    public static let ga2 = adaptiveColor(light: 0xE3E5E7, dark: 0x2F3134)
    public static let ga5 = adaptiveColor(light: 0x9499A0, dark: 0x757A81)
    public static let ga7 = adaptiveColor(light: 0x61666D, dark: 0xA2A7AE)
    public static let text1 = adaptiveColor(light: 0x18191C, dark: 0xE7E9EB)
    public static let vipName = adaptiveColor(light: 0xFB7299, dark: 0xD44E7D)

    private static func adaptiveColor(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        })
    }
}

/// macOS System Settings-style glossy colored rounded-square icon badge.
/// Intended for SettingsView sidebar categories; main app sidebar uses clean native SF Symbols.
public struct BiliIconTile: View {
    public let systemImage: String
    public let color: Color
    public var size: CGFloat
    public var iconSize: CGFloat?

    public init(
        systemImage: String,
        color: Color,
        size: CGFloat = 24,
        iconSize: CGFloat? = nil
    ) {
        self.systemImage = systemImage
        self.color = color
        self.size = size
        self.iconSize = iconSize
    }

    public var body: some View {
        let resolvedIconSize = iconSize ?? (size * 0.54)
        let cornerRadius = size * 0.27
        Image(systemName: systemImage)
            .font(.system(size: resolvedIconSize, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                ZStack {
                    color
                    LinearGradient(
                        colors: [.white.opacity(0.24), .clear, .black.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
    }
}

private struct BiliPureBlackThemeKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    var biliPureBlackTheme: Bool {
        get { self[BiliPureBlackThemeKey.self] }
        set { self[BiliPureBlackThemeKey.self] = newValue }
    }
}

/// Lightweight native content-layer card surface using system control background & hairline border.
/// Avoids per-card offscreen shadow compositing and hover animations for smooth 60/120fps scrolling.
private struct BiliCardSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isHovered: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.biliPureBlackTheme) private var pureBlackTheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let highContrast = colorSchemeContrast == .increased
        let isOLEDBlack = colorScheme == .dark && pureBlackTheme
        let fillColor: Color = {
            if isOLEDBlack {
                return isHovered ? Color(white: 0.11) : Color(white: 0.06)
            }
            let fillOpacity: Double
            if colorScheme == .dark {
                fillOpacity = isHovered ? 0.68 : 0.52
            } else {
                fillOpacity = isHovered ? 0.96 : 0.84
            }
            return Color(nsColor: .controlBackgroundColor).opacity(fillOpacity)
        }()
        let borderColor: Color = {
            if highContrast {
                return BiliPalette.highContrastBorder
            }
            if isOLEDBlack {
                return isHovered ? Color.white.opacity(0.22) : Color.white.opacity(0.11)
            }
            if colorScheme == .dark {
                return isHovered ? Color.white.opacity(0.15) : Color.white.opacity(0.07)
            }
            return isHovered ? BiliPalette.hairlineHover : Color.black.opacity(0.06)
        }()

        content
            .background(fillColor, in: shape)
            .overlay {
                shape
                    .strokeBorder(borderColor, lineWidth: highContrast ? 1.0 : 0.65)
                    .allowsHitTesting(false)
            }
    }
}

/// Pure floating Liquid Glass surface for overlays and floating chrome only (never for scroll content).
private struct BiliFloatingGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content.biliGlass(.regular, in: shape)
    }
}

public extension View {
    func biliCardSurface(
        cornerRadius: CGFloat = BiliRadius.card,
        isHovered: Bool = false
    ) -> some View {
        modifier(BiliCardSurfaceModifier(cornerRadius: cornerRadius, isHovered: isHovered))
    }

    func biliFloatingGlass(cornerRadius: CGFloat = BiliRadius.panel) -> some View {
        modifier(BiliFloatingGlassModifier(cornerRadius: cornerRadius))
    }
}

/// Clean macOS 26/27 sheet header: title on left, circular glass close button on right.
public struct BiliSheetHeader: View {
    public let title: String
    public var subtitle: String?
    public let onClose: () -> Void

    public init(title: String, subtitle: String? = nil, onClose: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .biliFont(.sectionTitle)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            closeButton
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("关闭")
        .help("关闭")
    }
}

/// Grouped card container for sheets and inspector panels.
public struct BiliPanelGroup<Content: View>: View {
    public let title: String?
    private let content: () -> Content

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    public var body: some View {
        let highContrast = colorSchemeContrast == .increased
        VStack(alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(title)
                    .biliFont(.meta)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.62),
                in: RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
                    .strokeBorder(
                        highContrast ? BiliPalette.highContrastBorder : BiliPalette.hairline,
                        lineWidth: highContrast ? 1.0 : 0.65
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Subtle inset hairline divider inside `BiliPanelGroup`.
public struct BiliPanelDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(BiliPalette.hairline)
            .frame(height: 0.65)
            .padding(.leading, 44)
            .padding(.trailing, 12)
    }
}

/// Uniform full-width interactive row for player/settings sheets.
public struct BiliSheetActionRow: View {
    public let icon: String
    public var iconColor: Color
    public let title: String
    public var subtitle: String?
    public var valueText: String?
    public var isDestructive: Bool
    public var showChevron: Bool
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        icon: String,
        iconColor: Color = .secondary,
        title: String,
        subtitle: String? = nil,
        valueText: String? = nil,
        isDestructive: Bool = false,
        showChevron: Bool = true,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
        self.valueText = valueText
        self.isDestructive = isDestructive
        self.showChevron = showChevron
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isDestructive ? Color.red : iconColor)
                    .frame(width: 22, alignment: .center)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .biliFont(.rowTitle)
                        .foregroundStyle(isDestructive ? Color.red : Color.primary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let valueText, !valueText.isEmpty {
                    Text(valueText)
                        .biliFont(.metric)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(minHeight: 40)
            .background(isHovered ? BiliPalette.subtleFillHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// Full-width picker row: icon + title on left, crisp capsule Menu on trailing edge.
/// Prevents macOS SwiftUI `Menu` from collapsing into a narrow centered pill.
public struct BiliSheetMenuRow<MenuContent: View>: View {
    public let icon: String
    public var iconColor: Color
    public let title: String
    public var subtitle: String?
    public let currentValue: String
    private let menuContent: () -> MenuContent

    @State private var isHovered = false

    public init(
        icon: String,
        iconColor: Color = .secondary,
        title: String,
        subtitle: String? = nil,
        currentValue: String,
        @ViewBuilder menuContent: @escaping () -> MenuContent
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
        self.currentValue = currentValue
        self.menuContent = menuContent
    }

    public var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 22, alignment: .center)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .biliFont(.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Menu {
                menuContent()
            } label: {
                HStack(spacing: 4) {
                    Text(currentValue)
                        .biliFont(.controlLabel)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(BiliPalette.subtleFill, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(BiliPalette.hairline, lineWidth: 0.6)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
        .background(isHovered ? BiliPalette.subtleFillHover : Color.clear)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// Stacked slider row: title on left, monospaced live value on right, slider below.
public struct BiliSliderRow: View {
    public let title: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public var step: Double?
    public let format: (Double) -> String

    public init(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil,
        format: @escaping (Double) -> String
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.format = format
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .biliFont(.rowTitle)
                Spacer(minLength: 8)
                Text(format(value))
                    .biliFont(.metric)
                    .foregroundStyle(.secondary)
            }
            if let step {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - LiLite-Inspired Lightweight Navigation & Micro-Interaction Primitives

/// Descriptor for tab/chip bar items.
public struct BiliTabOption<Selection: Hashable & Sendable>: Identifiable, Sendable {
    public let id: Selection
    public let title: String
    public let badge: String?

    public init(id: Selection, title: String, badge: String? = nil) {
        self.id = id
        self.title = title
        self.badge = badge
    }
}

/// Native macOS segmented tab bar backed by Apple's `Picker(.segmented)` (`NSSegmentedControl`).
public struct BiliUnderlineTabBar<Selection: Hashable & Sendable>: View {
    public let options: [BiliTabOption<Selection>]
    @Binding public var selection: Selection
    public var showBottomHairline: Bool
    public var horizontalPadding: CGFloat

    public init(
        options: [BiliTabOption<Selection>],
        selection: Binding<Selection>,
        showBottomHairline: Bool = true,
        horizontalPadding: CGFloat = 14
    ) {
        self.options = options
        self._selection = selection
        self.showBottomHairline = showBottomHairline
        self.horizontalPadding = horizontalPadding
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selection) {
                ForEach(options) { option in
                    if let badge = option.badge, !badge.isEmpty {
                        Text("\(option.title) \(badge)").tag(option.id)
                    } else {
                        Text(option.title).tag(option.id)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 8)

            if showBottomHairline {
                Divider()
            }
        }
    }
}

/// macOS 26/27 Liquid Glass capsule filter bar replacing legacy rectangular segmented controls in content areas.
public struct BiliFilterChipBar<Selection: Hashable & Sendable>: View {
    public let options: [BiliTabOption<Selection>]
    @Binding public var selection: Selection
    public var fullWidth: Bool
    public var useGlass: Bool

    @Namespace private var selectionNamespace
    @Environment(\.colorScheme) private var colorScheme

    public init(
        options: [BiliTabOption<Selection>],
        selection: Binding<Selection>,
        fullWidth: Bool = false,
        useGlass: Bool = true
    ) {
        self.options = options
        self._selection = selection
        self.fullWidth = fullWidth
        self.useGlass = useGlass
    }

    public var body: some View {
        let content = HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.id == selection
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        selection = option.id
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(option.title)
                            .biliFont(.controlLabel)
                            .fontWeight(isSelected ? .semibold : .regular)
                        if let badge = option.badge, !badge.isEmpty {
                            Text(badge)
                                .biliFont(.metric)
                                .foregroundStyle(isSelected ? Color.primary.opacity(0.75) : Color.secondary)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .frame(maxWidth: fullWidth ? .infinity : nil)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(
                                    colorScheme == .dark
                                        ? Color.white.opacity(0.16)
                                        : Color.white.opacity(0.88)
                                )
                                .shadow(
                                    color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08),
                                    radius: 2.5,
                                    y: 1
                                )
                                .matchedGeometryEffect(id: "biliFilterSelection", in: selectionNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)

        if useGlass {
            content
                .biliGlass(.regular, in: Capsule(), interactive: true)
        } else {
            content
                .background(BiliPalette.subtleFill, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(BiliPalette.hairline, lineWidth: 0.65)
                        .allowsHitTesting(false)
                }
        }
    }
}

/// macOS 26/27 capsule search field replacing legacy `.textFieldStyle(.roundedBorder)`.
public struct BiliCapsuleSearchField: View {
    public let placeholder: String
    @Binding public var text: String
    public var onSubmit: (() -> Void)?

    public init(
        _ placeholder: String,
        text: Binding<String>,
        onSubmit: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .biliFont(.controlLabel)
                .onSubmit {
                    onSubmit?()
                }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(BiliPalette.subtleFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(BiliPalette.hairline, lineWidth: 0.7)
                .allowsHitTesting(false)
        }
    }
}

/// Lightweight conditional disclosure container without `GeometryReader` or `PreferenceKey` layout loops.
public struct BiliHeightReveal<Content: View>: View {
    public let isOpen: Bool
    private let content: () -> Content

    public init(isOpen: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isOpen = isOpen
        self.content = content
    }

    public var body: some View {
        if isOpen {
            content()
        }
    }
}

/// Curated Apple-harmonized accent color presets (inspired by PiliPlus theme_color_type).
public struct BiliAccentColorPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Empty string means follow macOS system accent color.
    public let hex: String
    public let previewColor: Color

    public init(name: String, hex: String, previewColor: Color) {
        self.id = hex.isEmpty ? "system" : hex.uppercased()
        self.name = name
        self.hex = hex
        self.previewColor = previewColor
    }

    public static let allPresets: [BiliAccentColorPreset] = [
        BiliAccentColorPreset(name: "系统默认", hex: "", previewColor: .accentColor),
        BiliAccentColorPreset(name: "哔哩粉", hex: "#FB7299", previewColor: Color(red: 0.984, green: 0.447, blue: 0.600)),
        BiliAccentColorPreset(name: "青翠绿", hex: "#5CB67B", previewColor: Color(red: 0.361, green: 0.714, blue: 0.482)),
        BiliAccentColorPreset(name: "海蓝", hex: "#007AFF", previewColor: Color(red: 0.0, green: 0.478, blue: 1.0)),
        BiliAccentColorPreset(name: "靛蓝", hex: "#5856D6", previewColor: Color(red: 0.345, green: 0.337, blue: 0.839)),
        BiliAccentColorPreset(name: "紫罗兰", hex: "#AF52DE", previewColor: Color(red: 0.686, green: 0.322, blue: 0.871)),
        BiliAccentColorPreset(name: "珊瑚橙", hex: "#FF9500", previewColor: Color(red: 1.0, green: 0.584, blue: 0.0)),
        BiliAccentColorPreset(name: "绯红", hex: "#FF3B30", previewColor: Color(red: 1.0, green: 0.231, blue: 0.188)),
        BiliAccentColorPreset(name: "青碧", hex: "#30B0C7", previewColor: Color(red: 0.188, green: 0.690, blue: 0.780)),
    ]
}

public extension Color {
    /// Parses a `#RRGGBB` hex string into a SwiftUI `Color`, returning `nil` for empty / `"system"`.
    static func biliAccent(fromHex raw: String) -> Color? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "system" else { return nil }
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    /// Converts a SwiftUI `Color` into an uppercase `#RRGGBB` string via sRGB `NSColor`.
    var biliHexString: String? {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(max(0, min(1, rgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, rgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, rgb.blueComponent)) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

private struct BiliAccentColorEnvironmentKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

public extension EnvironmentValues {
    var biliAccentColor: Color? {
        get { self[BiliAccentColorEnvironmentKey.self] }
        set { self[BiliAccentColorEnvironmentKey.self] = newValue }
    }
}

@Observable
public final class BiliThemeAccentStore: @unchecked Sendable {
    public static let shared = BiliThemeAccentStore()
    public var color: Color = .accentColor

    private init() {}

    public static func update(hex raw: String) {
        let resolved = Color.biliAccent(fromHex: raw) ?? .accentColor
        if Thread.isMainThread {
            shared.color = resolved
        } else {
            DispatchQueue.main.async {
                shared.color = resolved
            }
        }
    }
}

public extension Color {
    /// Global app accent color that dynamically tracks the user's selected theme accent
    /// via `@Observable` (falling back to system `.accentColor` when set to Follow System).
    static var biliThemeAccent: Color {
        BiliThemeAccentStore.shared.color
    }
}

public extension View {
    /// Lightweight pass-through replacing heavy `keyframeAnimator` pop graphs.
    func biliActionPop(isActive: Bool) -> some View {
        self
    }

    /// Permanently hides AppKit `NSScrollView` vertical & horizontal scrollbars for the
    /// enclosing `ScrollView`, even when macOS System Settings -> Appearance -> "Show scroll bars"
    /// is set to "Always" or an external mouse is connected.
    /// Apply directly to the content inside a `ScrollView` so nested or sibling scroll views
    /// (such as comments panels) remain unaffected.
    func biliHideEnclosingScrollbars() -> some View {
        background(BiliHideEnclosingScrollbarsRepresentable())
    }
}

private struct BiliHideEnclosingScrollbarsRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> BiliHideScrollbarsProbeNSView {
        BiliHideScrollbarsProbeNSView()
    }

    func updateNSView(_ nsView: BiliHideScrollbarsProbeNSView, context: Context) {
        nsView.hideEnclosingScrollbarsIfNeeded()
    }
}

@MainActor
private final class BiliHideScrollbarsProbeNSView: NSView {
    private weak var observedScrollView: NSScrollView?
    private var verticalScrollerObservation: NSKeyValueObservation?
    private var horizontalScrollerObservation: NSKeyValueObservation?
    private var verticalScrollerHiddenObservation: NSKeyValueObservation?
    private var horizontalScrollerHiddenObservation: NSKeyValueObservation?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        hideEnclosingScrollbarsIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hideEnclosingScrollbarsIfNeeded()
    }

    override func layout() {
        super.layout()
        if observedScrollView == nil {
            hideEnclosingScrollbarsIfNeeded()
        }
    }

    func hideEnclosingScrollbarsIfNeeded() {
        if observedScrollView != nil { return }
        guard let scrollView = findEnclosingScrollView() else { return }
        applyHiddenState(to: scrollView)

        guard observedScrollView !== scrollView else { return }
        observedScrollView = scrollView
        verticalScrollerObservation = scrollView.observe(\.hasVerticalScroller, options: [.new]) { [weak self] sv, _ in
            Task { @MainActor [weak self, weak sv] in
                guard let self, let sv else { return }
                self.applyHiddenState(to: sv)
            }
        }
        horizontalScrollerObservation = scrollView.observe(\.hasHorizontalScroller, options: [.new]) { [weak self] sv, _ in
            Task { @MainActor [weak self, weak sv] in
                guard let self, let sv else { return }
                self.applyHiddenState(to: sv)
            }
        }
        if let vScroller = scrollView.verticalScroller {
            verticalScrollerHiddenObservation = vScroller.observe(\.isHidden, options: [.new]) { [weak self, weak scrollView] _, _ in
                Task { @MainActor [weak self, weak scrollView] in
                    guard let self, let scrollView else { return }
                    self.applyHiddenState(to: scrollView)
                }
            }
        }
        if let hScroller = scrollView.horizontalScroller {
            horizontalScrollerHiddenObservation = hScroller.observe(\.isHidden, options: [.new]) { [weak self, weak scrollView] _, _ in
                Task { @MainActor [weak self, weak scrollView] in
                    guard let self, let scrollView else { return }
                    self.applyHiddenState(to: scrollView)
                }
            }
        }
    }

    private func applyHiddenState(to scrollView: NSScrollView) {
        if scrollView.accessibilityIdentifier() != BiliOverlayScrollerEnforcer.permanentlyHiddenIdentifier {
            scrollView.setAccessibilityIdentifier(BiliOverlayScrollerEnforcer.permanentlyHiddenIdentifier)
        }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        if scrollView.hasVerticalScroller {
            scrollView.hasVerticalScroller = false
        }
        if scrollView.hasHorizontalScroller {
            scrollView.hasHorizontalScroller = false
        }
        if let vScroller = scrollView.verticalScroller {
            if !vScroller.isHidden { vScroller.isHidden = true }
            if vScroller.alphaValue != 0 { vScroller.alphaValue = 0 }
        }
        if let hScroller = scrollView.horizontalScroller {
            if !hScroller.isHidden { hScroller.isHidden = true }
            if hScroller.alphaValue != 0 { hScroller.alphaValue = 0 }
        }
    }

    private func findEnclosingScrollView() -> NSScrollView? {
        if let direct = enclosingScrollView {
            return direct
        }
        var cursor: NSView? = superview
        while let view = cursor {
            if let sv = view as? NSScrollView {
                return sv
            }
            cursor = view.superview
        }
        return nil
    }
}

/// Global overlay-scroller enforcer: ensures every non-permanently-hidden `NSScrollView`
/// across BiliMac uses `.overlay` + `autohidesScrollers = true` (hidden when idle, visible
/// only while actively scrolling), while strictly preserving scroll views permanently hidden
/// by `.biliHideEnclosingScrollbars()`.
@MainActor
public enum BiliOverlayScrollerEnforcer {
    public static let permanentlyHiddenIdentifier = "bili.permanentlyHiddenScrollbars"
    private static var isInstalled = false
    private static var observers: [NSObjectProtocol] = []

    public static func install() {
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
        guard !isInstalled else { return }
        isInstalled = true

        let nc = NotificationCenter.default
        let keyObs = nc.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                enforce(in: window)
            }
        }
        let scrollStartObs = nc.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let sv = notification.object as? NSScrollView else { return }
            MainActor.assumeIsolated {
                enforceSingle(sv)
            }
        }
        let scrollEndObs = nc.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let sv = notification.object as? NSScrollView else { return }
            MainActor.assumeIsolated {
                enforceSingle(sv)
            }
        }
        let styleObs = nc.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                enforceAllWindows()
            }
        }
        observers = [keyObs, scrollStartObs, scrollEndObs, styleObs]
        enforceAllWindows()
    }

    public static func enforceAllWindows() {
        for window in NSApp.windows {
            enforce(in: window)
        }
    }

    public static func enforce(in window: NSWindow) {
        guard let root = window.contentView else { return }
        enforceTree(in: root)
    }

    private static func enforceTree(in view: NSView) {
        if let sv = view as? NSScrollView {
            enforceSingle(sv)
        }
        for subview in view.subviews {
            enforceTree(in: subview)
        }
    }

    private static func enforceSingle(_ scrollView: NSScrollView) {
        if scrollView.accessibilityIdentifier() == permanentlyHiddenIdentifier {
            if scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = false }
            if scrollView.hasHorizontalScroller { scrollView.hasHorizontalScroller = false }
            if let v = scrollView.verticalScroller {
                if !v.isHidden { v.isHidden = true }
                if v.alphaValue != 0 { v.alphaValue = 0 }
            }
            if let h = scrollView.horizontalScroller {
                if !h.isHidden { h.isHidden = true }
                if h.alphaValue != 0 { h.alphaValue = 0 }
            }
            return
        }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
    }
}

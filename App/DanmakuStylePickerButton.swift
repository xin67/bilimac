import AppKit
import SwiftUI
import BiliDesign

/// Complete macOS 26+ Liquid Glass danmaku composer bar modeled after PiliPlus's clean inline layout
/// and elevated with Apple HIG geometry, vector TV-danmaku toggle icons, and spring-animated glass controls.
struct DanmakuComposerBarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @Binding var isDanmakuEnabled: Bool
    @Binding var draftText: String
    @Binding var sendMode: Int
    @Binding var sendFontSize: Int
    @Binding var sendColorRGB: UInt32
    @Binding var sendColorful: Bool
    let isSending: Bool

    let onToggleDanmaku: () -> Void
    let onOpenSettings: () -> Void
    let onSend: () -> Void

    @State private var isStylePopoverPresented = false
    @State private var isFieldFocused = false
    @State private var isHoveringToggle = false
    @State private var isHoveringSettings = false
    @State private var isHoveringStyle = false
    @State private var isHoveringSend = false
    @State private var styleFeedbackTick = 0
    @FocusState private var textFieldFocused: Bool

    private var canSend: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
    }

    var body: some View {
        BiliGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                // MARK: - Left: PiliPlus-inspired TV Danmaku Toggle + Settings Glass Controls
                HStack(spacing: 6) {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.74)) {
                            onToggleDanmaku()
                        }
                    } label: {
                        DanmakuTVToggleIcon(isEnabled: isDanmakuEnabled)
                            .frame(width: 34, height: 34)
                            .background {
                                Circle()
                                    .fill(
                                        isDanmakuEnabled
                                            ? Color.biliThemeAccent.opacity(isHoveringToggle ? 0.22 : 0.14)
                                            : (isHoveringToggle ? BiliPalette.subtleFillHover : Color.clear)
                                    )
                            }
                            .biliGlass(.regular, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .scaleEffect(isHoveringToggle ? 1.04 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: isHoveringToggle)
                    .onHover { isHoveringToggle = $0 }
                    .accessibilityLabel(isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")
                    .help(isDanmakuEnabled ? "关闭弹幕" : "开启弹幕")

                    Button {
                        onOpenSettings()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(isHoveringSettings ? .primary : .secondary)
                            .frame(width: 34, height: 34)
                            .biliGlass(.regular, in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .scaleEffect(isHoveringSettings ? 1.04 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: isHoveringSettings)
                    .onHover { isHoveringSettings = $0 }
                    .accessibilityLabel("弹幕设置与屏蔽")
                    .help("弹幕设置与屏蔽")
                }

                // MARK: - Right: Unified PiliPlus Inline Composer Capsule (A_ + Input + Clear + Paperplane)
                HStack(spacing: 8) {
                    // Leading `A_` Style Trigger Button
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                            isStylePopoverPresented.toggle()
                        }
                    } label: {
                        DanmakuTextFormatIcon(
                            colorRGB: sendColorRGB,
                            isColorful: sendColorful,
                            isActive: isStylePopoverPresented
                        )
                        .frame(width: 28, height: 28)
                        .background {
                            if isStylePopoverPresented || isHoveringStyle {
                                Circle()
                                    .fill(
                                        isStylePopoverPresented
                                            ? Color.biliThemeAccent.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                            : BiliPalette.subtleFillHover
                                    )
                            }
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .scaleEffect(isHoveringStyle ? 1.06 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: isHoveringStyle)
                    .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.75), value: styleFeedbackTick)
                    .onHover { isHoveringStyle = $0 }
                    .accessibilityLabel("弹幕字号、样式与颜色")
                    .help("调整弹幕字号、位置与颜色")
                    .popover(isPresented: $isStylePopoverPresented, arrowEdge: .top) {
                        DanmakuStylePopoverContent(
                            mode: $sendMode,
                            fontSize: $sendFontSize,
                            colorRGB: $sendColorRGB,
                            isColorful: $sendColorful,
                            onStylePicked: {
                                styleFeedbackTick += 1
                            }
                        )
                    }

                    // Input TextField
                    TextField("发一条友善的弹幕见证当下…", text: $draftText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.primary)
                        .focused($textFieldFocused)
                        .frame(minWidth: 80, maxWidth: .infinity)
                        .onSubmit {
                            if canSend {
                                onSend()
                            }
                        }
                        .onChange(of: textFieldFocused) { _, focused in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                isFieldFocused = focused
                            }
                        }

                    // Quick Clear Button (matching PiliPlus)
                    if !draftText.isEmpty && !isSending {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                                draftText = ""
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(.secondary.opacity(0.72))
                        }
                        .buttonStyle(.plain)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                        .help("清空输入")
                    }

                    // Trailing Send Icon Button (PiliPlus Paperplane + Apple Liquid Glass Accent)
                    Button {
                        onSend()
                    } label: {
                        ZStack {
                            if isSending {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "paperplane.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(
                                        canSend
                                            ? Color.white
                                            : Color.secondary.opacity(colorScheme == .dark ? 0.52 : 0.45)
                                    )
                                    .offset(x: -0.5, y: 0.5)
                                    .symbolEffect(.bounce, value: reduceMotion ? false : canSend)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .background {
                            if canSend {
                                Circle()
                                    .fill(Color.biliThemeAccent)
                                    .shadow(color: Color.biliThemeAccent.opacity(0.35), radius: 5, y: 1)
                            } else {
                                Circle()
                                    .fill(Color.clear)
                            }
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .scaleEffect(canSend && isHoveringSend ? 1.07 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: canSend)
                    .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.72), value: isHoveringSend)
                    .onHover { isHoveringSend = $0 }
                    .accessibilityLabel("发送弹幕")
                    .help("发送弹幕 (Return)")
                }
                .padding(.leading, 6)
                .padding(.trailing, 5)
                .frame(height: 36)
                .biliGlass(.regular, in: Capsule(), interactive: false)
                .overlay {
                    Capsule()
                        .strokeBorder(
                            isFieldFocused || isStylePopoverPresented
                                ? Color.biliThemeAccent.opacity(colorScheme == .dark ? 0.55 : 0.45)
                                : BiliPalette.hairline,
                            lineWidth: isFieldFocused || isStylePopoverPresented ? 1.0 : 0.6
                        )
                        .allowsHitTesting(false)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isFieldFocused)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isStylePopoverPresented)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }
}

// MARK: - PiliPlus-Inspired Vector TV Danmaku Toggle Icon (On: TV+弹+✓ / Off: TV+弹+🚫)

struct DanmakuTVToggleIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isEnabled: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // TV Frame with antennae + crisp "弹" character
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let strokeColor: Color = isEnabled ? .biliThemeAccent : .secondary

                // Antennae
                var antennae = Path()
                antennae.move(to: CGPoint(x: w * 0.34, y: h * 0.13))
                antennae.addLine(to: CGPoint(x: w * 0.45, y: h * 0.25))
                antennae.move(to: CGPoint(x: w * 0.66, y: h * 0.13))
                antennae.addLine(to: CGPoint(x: w * 0.55, y: h * 0.25))
                context.stroke(
                    antennae,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
                )

                // Rounded TV body with bottom-right cutout for badge
                let bodyRect = CGRect(x: w * 0.14, y: h * 0.25, width: w * 0.72, height: h * 0.56)
                let tvPath = Path(roundedRect: bodyRect, cornerRadius: 4.5, style: .continuous)
                context.stroke(
                    tvPath,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
                )
            }
            .frame(width: 22, height: 22)
            .overlay {
                Text("弹")
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isEnabled ? Color.biliThemeAccent : Color.secondary)
                    .offset(x: -0.5, y: 1.5)
            }
            // Cutout badge at bottom-right matching PiliPlus TV-Danmaku On/Off iconography
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 11, height: 11)
                    Image(systemName: isEnabled ? "checkmark.circle.fill" : "nosign")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(isEnabled ? Color.biliThemeAccent : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .offset(x: 2.5, y: 1.5)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.74), value: isEnabled)
    }
}

// MARK: - PiliPlus-Inspired `A` + Live Color Underline Icon

struct DanmakuTextFormatIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    let colorRGB: UInt32
    let isColorful: Bool
    let isActive: Bool

    private static let rainbowGradient = LinearGradient(
        colors: [
            Color(red: 0.87, green: 0.58, blue: 0.85), // #DD94DA (PiliPlus VIP start)
            Color(red: 0.98, green: 0.45, blue: 0.60), // BiliPink accent
            Color(red: 0.45, green: 0.70, blue: 0.92), // #72B2EA (PiliPlus VIP end)
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    private var underlineColor: Color {
        if colorRGB == 0xFFFFFF {
            return isActive
                ? Color.biliThemeAccent
                : (colorScheme == .dark ? Color.white.opacity(0.88) : Color.primary.opacity(0.75))
        }
        return Color(
            red: Double((colorRGB >> 16) & 0xFF) / 255.0,
            green: Double((colorRGB >> 8) & 0xFF) / 255.0,
            blue: Double(colorRGB & 0xFF) / 255.0
        )
    }

    var body: some View {
        VStack(spacing: 1.5) {
            Text("A")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(
                    isActive
                        ? Color.biliThemeAccent
                        : Color.primary.opacity(colorScheme == .dark ? 0.88 : 0.78)
                )
                .lineLimit(1)

            Capsule()
                .fill(
                    isColorful
                        ? AnyShapeStyle(Self.rainbowGradient)
                        : AnyShapeStyle(underlineColor)
                )
                .frame(width: 14, height: 2.4)
                .shadow(
                    color: (isColorful ? BiliPalette.biliPink : underlineColor).opacity(0.35),
                    radius: 2,
                    y: 0.5
                )
        }
        .offset(y: -0.5)
    }
}

// MARK: - PiliPlus-Modeled Liquid Glass Danmaku Style Popover

private struct DanmakuStylePopoverContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Binding var mode: Int
    @Binding var fontSize: Int
    @Binding var colorRGB: UInt32
    @Binding var isColorful: Bool
    let onStylePicked: () -> Void

    @Namespace private var sizePillNamespace
    @Namespace private var modePillNamespace
    @State private var hoveredSwatchKey: String?

    private struct FontSizeOption: Identifiable {
        let id: Int
        let title: String
    }

    private struct ModeOption: Identifiable {
        let id: Int
        let title: String
        let symbol: String
    }

    private struct ColorSwatch: Identifiable {
        let id: UInt32
        let name: String
        var color: Color {
            Color(
                red: Double((id >> 16) & 0xFF) / 255.0,
                green: Double((id >> 8) & 0xFF) / 255.0,
                blue: Double(id & 0xFF) / 255.0
            )
        }
        var isVeryLight: Bool {
            let r = Double((id >> 16) & 0xFF) / 255.0
            let g = Double((id >> 8) & 0xFF) / 255.0
            let b = Double(id & 0xFF) / 255.0
            return (0.299 * r + 0.587 * g + 0.114 * b) > 0.82
        }
        var isVeryDark: Bool {
            let r = Double((id >> 16) & 0xFF) / 255.0
            let g = Double((id >> 8) & 0xFF) / 255.0
            let b = Double(id & 0xFF) / 255.0
            return (0.299 * r + 0.587 * g + 0.114 * b) < 0.22
        }
    }

    private static let fontSizeOptions: [FontSizeOption] = [
        FontSizeOption(id: 18, title: "小"),
        FontSizeOption(id: 25, title: "标准"),
    ]

    private static let modeOptions: [ModeOption] = [
        ModeOption(id: 1, title: "滚动", symbol: "rectangle.center.inset.filled"),
        ModeOption(id: 5, title: "顶部", symbol: "rectangle.topthird.inset.filled"),
        ModeOption(id: 4, title: "底部", symbol: "rectangle.bottomthird.inset.filled"),
    ]

    /// Exact 14 official Bilibili / PiliPlus danmaku palette colors.
    private static let colorSwatches: [ColorSwatch] = [
        ColorSwatch(id: 0xFFFFFF, name: "纯白"),
        ColorSwatch(id: 0xFE0302, name: "赤红"),
        ColorSwatch(id: 0xFF7204, name: "活力橙"),
        ColorSwatch(id: 0xFFAA02, name: "橘黄"),
        ColorSwatch(id: 0xFFD302, name: "明黄"),
        ColorSwatch(id: 0xFFFF00, name: "柠檬黄"),
        ColorSwatch(id: 0xA0EE00, name: "嫩绿"),
        ColorSwatch(id: 0x00CD00, name: "翠绿"),
        ColorSwatch(id: 0x019899, name: "青绿"),
        ColorSwatch(id: 0x4266BE, name: "靛蓝"),
        ColorSwatch(id: 0x89D5FF, name: "天蓝"),
        ColorSwatch(id: 0xCC0273, name: "品红"),
        ColorSwatch(id: 0x222222, name: "曜石黑"),
        ColorSwatch(id: 0x9B9B9B, name: "高级灰"),
    ]

    private static let vipGradient = LinearGradient(
        colors: [
            Color(red: 0.87, green: 0.58, blue: 0.85), // #DD94DA
            Color(red: 0.45, green: 0.70, blue: 0.92), // #72B2EA
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    private var customColorBinding: Binding<Color> {
        Binding(
            get: {
                Color(
                    red: Double((colorRGB >> 16) & 0xFF) / 255.0,
                    green: Double((colorRGB >> 8) & 0xFF) / 255.0,
                    blue: Double(colorRGB & 0xFF) / 255.0
                )
            },
            set: { newColor in
                let nsColor = NSColor(newColor).usingColorSpace(.sRGB) ?? NSColor.white
                let r = UInt32(max(0, min(255, Int((nsColor.redComponent * 255.0).rounded()))))
                let g = UInt32(max(0, min(255, Int((nsColor.greenComponent * 255.0).rounded()))))
                let b = UInt32(max(0, min(255, Int((nsColor.blueComponent * 255.0).rounded()))))
                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.75)) {
                    isColorful = false
                    colorRGB = (r << 16) | (g << 8) | b
                }
                onStylePicked()
            }
        )
    }

    private var isCustomColorSelected: Bool {
        !isColorful && !Self.colorSwatches.contains(where: { $0.id == colorRGB })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // MARK: - Row 1: 弹幕字号 (小 / 标准)
            HStack(alignment: .center, spacing: 14) {
                Text("弹幕字号")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)

                HStack(spacing: 4) {
                    ForEach(Self.fontSizeOptions) { option in
                        let isSelected = (fontSize == option.id)
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                fontSize = option.id
                            }
                            onStylePicked()
                        } label: {
                            Text(option.title)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.biliThemeAccent : Color.primary.opacity(0.75))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.biliThemeAccent.opacity(colorScheme == .dark ? 0.22 : 0.14))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(Color.biliThemeAccent.opacity(0.36), lineWidth: 0.8)
                                            }
                                            .matchedGeometryEffect(id: "dmSizePill", in: sizePillNamespace)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(BiliPalette.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(BiliPalette.hairline, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }

            // MARK: - Row 2: 弹幕样式 (滚动 / 顶部 / 底部)
            HStack(alignment: .center, spacing: 14) {
                Text("弹幕样式")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)

                HStack(spacing: 4) {
                    ForEach(Self.modeOptions) { option in
                        let isSelected = (mode == option.id)
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                mode = option.id
                            }
                            onStylePicked()
                        } label: {
                            HStack(spacing: 4.5) {
                                Image(systemName: option.symbol)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                Text(option.title)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            }
                            .foregroundStyle(isSelected ? Color.biliThemeAccent : Color.primary.opacity(0.75))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.biliThemeAccent.opacity(colorScheme == .dark ? 0.22 : 0.14))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color.biliThemeAccent.opacity(0.36), lineWidth: 0.8)
                                        }
                                        .matchedGeometryEffect(id: "dmModePill", in: modePillNamespace)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(BiliPalette.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(BiliPalette.hairline, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }

            // MARK: - Row 3: 弹幕颜色 (14 Official + VIP Gradient + Custom Picker in 8×2 Rounded-Square Grid)
            HStack(alignment: .top, spacing: 14) {
                Text("弹幕颜色")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)
                    .padding(.top, 5)

                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 8),
                    spacing: 6
                ) {
                    ForEach(Self.colorSwatches) { swatch in
                        let isSelected = !isColorful && colorRGB == swatch.id
                        let key = "c_\(swatch.id)"
                        let isHovered = hoveredSwatchKey == key
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72)) {
                                isColorful = false
                                colorRGB = swatch.id
                            }
                            onStylePicked()
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(swatch.color)
                                    .frame(width: 22, height: 22)
                                    .overlay {
                                        if swatch.isVeryLight || swatch.isVeryDark {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(
                                                    swatch.isVeryLight
                                                        ? Color.black.opacity(0.18)
                                                        : Color.white.opacity(0.22),
                                                    lineWidth: 0.65
                                                )
                                        }
                                    }

                                if isSelected {
                                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                        .strokeBorder(Color.biliThemeAccent, lineWidth: 2)
                                        .frame(width: 28, height: 28)
                                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                                }
                            }
                            .frame(width: 28, height: 28)
                            .scaleEffect(isHovered ? 1.12 : 1.0)
                            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.72), value: isHovered)
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredSwatchKey = hovering ? key : (hoveredSwatchKey == key ? nil : hoveredSwatchKey)
                        }
                        .help(swatch.name)
                        .accessibilityLabel("弹幕颜色：\(swatch.name)")
                    }

                    // 15th tile: VIP Rainbow Gradient (matching PiliPlus gradient square with inner white highlight)
                    let vipHovered = hoveredSwatchKey == "vip"
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.72)) {
                            isColorful.toggle()
                        }
                        onStylePicked()
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Self.vipGradient)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.white)
                                }

                            if isColorful {
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .strokeBorder(Color.biliThemeAccent, lineWidth: 2)
                                    .frame(width: 28, height: 28)
                                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                            }
                        }
                        .frame(width: 28, height: 28)
                        .scaleEffect(vipHovered ? 1.12 : 1.0)
                        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.72), value: vipHovered)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredSwatchKey = hovering ? "vip" : (hoveredSwatchKey == "vip" ? nil : hoveredSwatchKey)
                    }
                    .help("大会员渐变炫彩")
                    .accessibilityLabel("大会员渐变炫彩")

                    // 16th tile: Custom Color Picker (matching PiliPlus pencil/custom swatch)
                    let customHovered = hoveredSwatchKey == "custom"
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                isCustomColorSelected
                                    ? customColorBinding.wrappedValue
                                    : BiliPalette.subtleFillHover
                            )
                            .frame(width: 22, height: 22)
                            .overlay {
                                Image(systemName: "eyedropper")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(isCustomColorSelected ? .white : .secondary)
                            }

                        if isCustomColorSelected {
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .strokeBorder(Color.biliThemeAccent, lineWidth: 2)
                                .frame(width: 28, height: 28)
                        }

                        ColorPicker("", selection: customColorBinding, supportsOpacity: false)
                            .labelsHidden()
                            .opacity(0.02)
                            .frame(width: 26, height: 26)
                    }
                    .frame(width: 28, height: 28)
                    .scaleEffect(customHovered ? 1.12 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.72), value: customHovered)
                    .onHover { hovering in
                        hoveredSwatchKey = hovering ? "custom" : (hoveredSwatchKey == "custom" ? nil : hoveredSwatchKey)
                    }
                    .help("自定义弹幕颜色")
                    .accessibilityLabel("自定义弹幕颜色")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 366)
    }
}

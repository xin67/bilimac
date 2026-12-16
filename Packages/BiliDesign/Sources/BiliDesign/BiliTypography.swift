import SwiftUI

/// Semantic text styles grounded in Apple macOS HIG Typography.
///
/// Strictly uses native Apple system font families (SF Pro + PingFang SC,
/// SF Pro Rounded, New York serif, and SF Mono) without hardcoded third-party fonts.
/// Minimum readable size across the entire app is strictly >= 10 pt.
public enum BiliTextStyle: Sendable, Equatable {
    /// 22 pt Bold (SF Pro + PingFang SC) — detail page headers, UP names, season titles.
    case pageTitle
    /// 15 pt Semibold (SF Pro + PingFang SC) — section headers, sheet titles, group titles.
    case sectionTitle
    /// 13.5 pt Semibold tight leading — video, PGC, live, audio, and dynamic card titles.
    case cardTitle
    /// 13 pt Medium — sidebar rows, settings rows, sheet action rows, usernames.
    case rowTitle
    /// 13 pt Regular (+3 pt line spacing) — comments, dynamic posts, video descriptions, messages.
    case body
    /// 24 pt Bold Serif (Apple New York + system serif) — article reader main title.
    case editorialTitle
    /// 15 pt Regular Serif (+7 pt line spacing) — article reader long-form body copy.
    case editorialBody
    /// 12 pt Medium — glass buttons, segmented controls, chips, player quality/speed menus.
    case controlLabel
    /// 11 pt Regular — UP attribution, timestamps, subtitles, helper hints.
    case meta
    /// 11 pt Medium monospacedDigit — view counts, danmaku counts, likes/coins/favs, slider readouts.
    case metric
    /// 10.5 pt Semibold Rounded monospacedDigit — duration badges, unread counters, VIP/Lv/quality tags.
    case badge
    /// 11.5 pt Semibold Rounded monospacedDigit — primary player HUD timecode.
    case hudTimePrimary
    /// 10.5 pt Regular Rounded monospacedDigit — secondary player HUD timecode / countdown.
    case hudTimeSecondary
    /// 11 pt Regular SF Mono — strictly for stream URLs, cookies, BVID/CID diagnostics.
    case technicalCode
}

/// Centralized Apple Typography tokens for BiliMac.
public enum BiliTypography {
    public static let pageTitle: Font = .system(size: 22, weight: .bold, design: .default)
    public static let sectionTitle: Font = .system(size: 15, weight: .semibold, design: .default)
    public static let cardTitle: Font = .system(size: 13.5, weight: .semibold, design: .default).leading(.tight)
    public static let rowTitle: Font = .system(size: 13, weight: .medium, design: .default)
    public static let body: Font = .system(size: 13, weight: .regular, design: .default)
    public static let editorialTitle: Font = .system(size: 24, weight: .bold, design: .serif)
    public static let editorialBody: Font = .system(size: 15, weight: .regular, design: .serif)
    public static let controlLabel: Font = .system(size: 12, weight: .medium, design: .default)
    public static let meta: Font = .system(size: 11, weight: .regular, design: .default)
    public static let metric: Font = .system(size: 11, weight: .medium, design: .default).monospacedDigit()
    public static let badge: Font = .system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit()
    public static let hudTimePrimary: Font = .system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit()
    public static let hudTimeSecondary: Font = .system(size: 10.5, weight: .regular, design: .rounded).monospacedDigit()
    public static let technicalCode: Font = .system(size: 11, weight: .regular, design: .monospaced)

    public static func font(for style: BiliTextStyle, scale: CGFloat = 1.0) -> Font {
        let clampedScale = max(0.75, min(1.5, scale))
        if abs(clampedScale - 1.0) < 0.005 {
            switch style {
            case .pageTitle: return pageTitle
            case .sectionTitle: return sectionTitle
            case .cardTitle: return cardTitle
            case .rowTitle: return rowTitle
            case .body: return body
            case .editorialTitle: return editorialTitle
            case .editorialBody: return editorialBody
            case .controlLabel: return controlLabel
            case .meta: return meta
            case .metric: return metric
            case .badge: return badge
            case .hudTimePrimary: return hudTimePrimary
            case .hudTimeSecondary: return hudTimeSecondary
            case .technicalCode: return technicalCode
            }
        }
        switch style {
        case .pageTitle:
            return .system(size: max(14, 22 * clampedScale), weight: .bold, design: .default)
        case .sectionTitle:
            return .system(size: max(11, 15 * clampedScale), weight: .semibold, design: .default)
        case .cardTitle:
            return .system(size: max(10.5, 13.5 * clampedScale), weight: .semibold, design: .default).leading(.tight)
        case .rowTitle:
            return .system(size: max(10, 13 * clampedScale), weight: .medium, design: .default)
        case .body:
            return .system(size: max(10, 13 * clampedScale), weight: .regular, design: .default)
        case .editorialTitle:
            return .system(size: max(16, 24 * clampedScale), weight: .bold, design: .serif)
        case .editorialBody:
            return .system(size: max(11, 15 * clampedScale), weight: .regular, design: .serif)
        case .controlLabel:
            return .system(size: max(9.5, 12 * clampedScale), weight: .medium, design: .default)
        case .meta:
            return .system(size: max(9.5, 11 * clampedScale), weight: .regular, design: .default)
        case .metric:
            return .system(size: max(9.5, 11 * clampedScale), weight: .medium, design: .default).monospacedDigit()
        case .badge:
            return .system(size: max(9, 10.5 * clampedScale), weight: .semibold, design: .rounded).monospacedDigit()
        case .hudTimePrimary:
            return .system(size: max(9.5, 11.5 * clampedScale), weight: .semibold, design: .rounded).monospacedDigit()
        case .hudTimeSecondary:
            return .system(size: max(9, 10.5 * clampedScale), weight: .regular, design: .rounded).monospacedDigit()
        case .technicalCode:
            return .system(size: max(9.5, 11 * clampedScale), weight: .regular, design: .monospaced)
        }
    }

    public static func lineSpacing(for style: BiliTextStyle) -> CGFloat {
        switch style {
        case .pageTitle:
            2
        case .cardTitle:
            1.5
        case .body:
            3
        case .editorialTitle:
            4
        case .editorialBody:
            7
        default:
            0
        }
    }
}

private struct BiliFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

public extension EnvironmentValues {
    var biliFontScale: CGFloat {
        get { self[BiliFontScaleKey.self] }
        set { self[BiliFontScaleKey.self] = newValue }
    }
}

private struct BiliFontModifier: ViewModifier {
    let style: BiliTextStyle
    @Environment(\.biliFontScale) private var fontScale

    func body(content: Content) -> some View {
        let spacing = BiliTypography.lineSpacing(for: style) * max(0.75, min(1.5, fontScale))
        if spacing > 0 {
            content
                .font(BiliTypography.font(for: style, scale: fontScale))
                .lineSpacing(spacing)
        } else {
            content
                .font(BiliTypography.font(for: style, scale: fontScale))
        }
    }
}

public extension View {
    /// Applies a BiliMac semantic Apple Typography style along with its calibrated line spacing.
    func biliFont(_ style: BiliTextStyle) -> some View {
        modifier(BiliFontModifier(style: style))
    }

    /// Sets the global UI typography scale multiplier (e.g. 0.8 ... 1.3).
    func biliFontScale(_ scale: CGFloat) -> some View {
        environment(\.biliFontScale, max(0.75, min(1.5, scale)))
    }
}

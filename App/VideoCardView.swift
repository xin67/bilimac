import SwiftUI
import BiliAPI
import BiliDesign

enum BiliNumberFormatter {
    static func formatCount(_ count: Int64) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(max(0, count))"
    }
}

struct VideoCardContextAction {
    let title: String
    let systemImage: String
    let role: ButtonRole?
    let action: () -> Void

    init(
        title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.role = role
        self.action = action
    }
}

struct VideoCardActionHandlers {
    var onOpenOwnerSpace: ((UserSpaceRoute) -> Void)?
    var onAddToWatchLater: ((VideoCardItem) -> Void)?
    var onNotInterested: ((VideoCardItem) -> Void)?
    var onBlockOwner: ((VideoCardItem) -> Void)?
}

/// Hover highlight modifier that attaches `.onHover` to the interactive card container
/// while keeping the highlight stroke/fill non-hit-testing so clicks and `NavigationLink`s pass through.
private struct BiliCardHoverHighlightModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let cornerRadius: CGFloat
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        (isDark ? Color.white : Color.black).opacity(isHovered ? (isDark ? 0.20 : 0.12) : 0.0),
                        lineWidth: 0.85
                    )
                    .background(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill((isDark ? Color.white : Color.black).opacity(isHovered ? (isDark ? 0.035 : 0.025) : 0.0))
                    )
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isHovered)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { hovering in
                if isHovered != hovering {
                    isHovered = hovering
                }
            }
    }
}

/// Shared leaf hover modifier for media covers (video / PGC / live / dynamic).
/// Keeps `@State isHovered` isolated inside the modifier so hovering a card never
/// invalidates the parent card `body`, while keeping scale, sheen, and rim parameters unified.
private struct BiliCoverHoverEffectModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let cornerRadius: CGFloat
    let topCornersOnly: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let zoomAnim: Animation? = reduceMotion ? nil : .easeOut(duration: 0.22)
        let glowAnim: Animation? = reduceMotion ? nil : .easeOut(duration: 0.20)
        content
            .scaleEffect(isHovered && !reduceMotion ? 1.035 : 1.0)
            .animation(zoomAnim, value: isHovered)
            .overlay {
                LinearGradient(
                    colors: [
                        Color.white.opacity(isHovered ? 0.20 : 0.0),
                        Color.white.opacity(isHovered ? 0.06 : 0.0),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .animation(glowAnim, value: isHovered)
                .allowsHitTesting(false)
            }
            .overlay {
                if topCornersOnly {
                    UnevenRoundedRectangle(
                        topLeadingRadius: cornerRadius,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: cornerRadius,
                        style: .continuous
                    )
                    .strokeBorder(Color.white.opacity(isHovered ? 0.24 : 0.0), lineWidth: 0.8)
                    .animation(glowAnim, value: isHovered)
                    .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(isHovered ? 0.24 : 0.0), lineWidth: 0.8)
                        .animation(glowAnim, value: isHovered)
                        .allowsHitTesting(false)
                }
            }
            .onHover { hovering in
                if isHovered != hovering {
                    isHovered = hovering
                }
            }
    }
}

extension View {
    func biliCardHoverHighlight(cornerRadius: CGFloat) -> some View {
        modifier(BiliCardHoverHighlightModifier(cornerRadius: cornerRadius))
    }

    func biliCoverHoverEffect(cornerRadius: CGFloat, topCornersOnly: Bool = false) -> some View {
        modifier(BiliCoverHoverEffectModifier(cornerRadius: cornerRadius, topCornersOnly: topCornersOnly))
    }
}

struct VideoCardView: View, Equatable {
    nonisolated static func == (lhs: VideoCardView, rhs: VideoCardView) -> Bool {
        lhs.item == rhs.item
            && lhs.badgeText == rhs.badgeText
            && lhs.rankNumber == rhs.rankNumber
            && (lhs.coverAnchorBox === rhs.coverAnchorBox)
    }
    @State private var isShowingBlockConfirm = false

    let item: VideoCardItem
    var badgeText: String? = nil
    var rankNumber: Int? = nil
    var extraContextAction: VideoCardContextAction? = nil
    var actionHandlers: VideoCardActionHandlers? = nil
    var coverAnchorBox: CoverFrameAnchorBox? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            coverSection
            metaSection
        }
        .biliCardSurface(cornerRadius: BiliRadius.card, isHovered: false)
        .biliCardHoverHighlight(cornerRadius: BiliRadius.card)
        .contextMenu {
            cardMenuItems
        }
        .confirmationDialog(
            blockConfirmTitle,
            isPresented: $isShowingBlockConfirm,
            titleVisibility: .visible
        ) {
            Button("拉黑并屏蔽其视频", role: .destructive) {
                actionHandlers?.onBlockOwner?(item)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("拉黑后将不再在推荐流中展示该 UP 主的内容，可在「设置 → 隐私设置」中取消拉黑。")
        }
    }

    private var blockConfirmTitle: String {
        let name = item.owner.name.isEmpty ? "UID \(item.owner.mid)" : item.owner.name
        return "确定拉黑 UP 主「\(name)」吗？"
    }

    private var coverSection: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                BiliCachedImage(urlString: item.pic, contentMode: .fill) {
                    coverPlaceholder(symbol: "play.rectangle")
                }
                .biliCoverHoverEffect(cornerRadius: BiliRadius.card, topCornersOnly: true)
            }
            .overlay(alignment: .topLeading) {
                if let rank = rankNumber, rank > 0 {
                    rankBadge(rank)
                        .padding(7)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                coverOverlayBar
                    .allowsHitTesting(false)
            }
            .clipped()
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: BiliRadius.card,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: BiliRadius.card,
                    style: .continuous
                )
            )
            .background {
                if let coverAnchorBox {
                    HeroCoverFrameAnchorView(box: coverAnchorBox)
                }
            }
    }

    private func rankBadge(_ rank: Int) -> some View {
        let gradient: LinearGradient = switch rank {
        case 1:
            LinearGradient(
                colors: [Color(red: 0.98, green: 0.72, blue: 0.16), Color(red: 0.87, green: 0.49, blue: 0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 2:
            LinearGradient(
                colors: [Color(red: 0.66, green: 0.72, blue: 0.80), Color(red: 0.45, green: 0.51, blue: 0.60)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 3:
            LinearGradient(
                colors: [Color(red: 0.86, green: 0.51, blue: 0.30), Color(red: 0.68, green: 0.33, blue: 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        default:
            LinearGradient(
                colors: [Color.black.opacity(0.72), Color.black.opacity(0.64)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        return Text("\(rank)")
            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, rank < 10 ? 7 : 6)
            .padding(.vertical, 2.5)
            .background(gradient, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(.white.opacity(rank <= 3 ? 0.35 : 0.16), lineWidth: 0.6)
            }
    }

    private var metaSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.title)
                .biliFont(.cardTitle)
                .foregroundStyle(BiliPalette.text1)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)

            HStack(spacing: 5) {
                Text("UP")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(BiliPalette.ga5)
                    .padding(.horizontal, 3.5)
                    .padding(.vertical, 1)
                    .overlay {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(BiliPalette.ga5.opacity(0.65), lineWidth: 0.9)
                    }
                Text(item.owner.name.isEmpty ? "未知 UP" : item.owner.name)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .biliFont(.meta)
            .foregroundStyle(BiliPalette.ga7)

            HStack(spacing: 10) {
                if item.stat.view > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "play.circle")
                        Text(BiliNumberFormatter.formatCount(item.stat.view))
                    }
                }
                if item.stat.danmaku > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "text.bubble")
                        Text(BiliNumberFormatter.formatCount(item.stat.danmaku))
                    }
                }
                Spacer(minLength: 4)
                cardMoreMenuButton
            }
            .biliFont(.metric)
            .foregroundStyle(BiliPalette.ga5)
            .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }

    private var cardMoreMenuButton: some View {
        Menu {
            cardMenuItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 18)
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(0.72)
        .help("更多操作")
    }

    @ViewBuilder
    private var cardMenuItems: some View {
        if item.owner.mid > 0, let onOpenSpace = actionHandlers?.onOpenOwnerSpace {
            Button {
                onOpenSpace(
                    UserSpaceRoute(
                        mid: item.owner.mid,
                        name: item.owner.name,
                        face: item.owner.face
                    )
                )
            } label: {
                Label("查看 UP 主", systemImage: "person.crop.circle")
            }
        }

        if let onWatchLater = actionHandlers?.onAddToWatchLater {
            Button {
                onWatchLater(item)
            } label: {
                Label("稍后再看", systemImage: "clock")
            }
        }


        if actionHandlers?.onNotInterested != nil || actionHandlers?.onBlockOwner != nil || extraContextAction != nil {
            Divider()
        }

        if let onNotInterested = actionHandlers?.onNotInterested {
            Button {
                onNotInterested(item)
            } label: {
                Label("不感兴趣…", systemImage: "hand.thumbsdown")
            }
        } else if let extraContextAction {
            Button(role: extraContextAction.role) {
                extraContextAction.action()
            } label: {
                Label(extraContextAction.title, systemImage: extraContextAction.systemImage)
            }
        }

        if item.owner.mid > 0, actionHandlers?.onBlockOwner != nil {
            Button(role: .destructive) {
                isShowingBlockConfirm = true
            } label: {
                Label("拉黑 UP 主…", systemImage: "person.crop.circle.badge.xmark")
            }
        }
    }

    private var coverOverlayBar: some View {
        HStack {
            Spacer(minLength: 4)
            if let badgeText, !badgeText.isEmpty {
                Text(badgeText)
                    .biliFont(.metric)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else if item.duration > 0 {
                Text(BiliDurationParser.format(item.duration))
                    .biliFont(.metric)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(7)
    }

    private func coverPlaceholder(symbol: String) -> some View {
        BiliCoverPlaceholderView(systemImage: symbol)
    }
}

struct VideoCardSkeletonView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var placeholderColor: Color {
        (colorScheme == .dark ? Color.white : Color.black).opacity(colorScheme == .dark ? 0.075 : 0.065)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    BiliCoverPlaceholderView(systemImage: "tv", showShimmer: false)
                }
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: BiliRadius.card,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: BiliRadius.card,
                        style: .continuous
                    )
                )

            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(placeholderColor)
                    .frame(height: 13)
                    .frame(maxWidth: .infinity)

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(placeholderColor)
                    .frame(width: 148, height: 13)

                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(placeholderColor)
                        .frame(width: 22, height: 11)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(placeholderColor)
                        .frame(width: 84, height: 11)
                    Spacer(minLength: 4)
                }
                .padding(.top, 2)

                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(placeholderColor)
                        .frame(width: 48, height: 10)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(placeholderColor)
                        .frame(width: 42, height: 10)
                    Spacer(minLength: 4)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 9)
            .padding(.bottom, 10)
        }
        .biliCardSurface(cornerRadius: BiliRadius.card)
        .biliShimmer()
        .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct PgcCardSkeletonView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var placeholderColor: Color {
        (colorScheme == .dark ? Color.white : Color.black).opacity(colorScheme == .dark ? 0.075 : 0.065)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    BiliCoverPlaceholderView(systemImage: "film.stack", showShimmer: false)
                }
                .biliConcentricClip(fallbackRadius: BiliRadius.cardInner)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(placeholderColor)
                .frame(height: 13)
                .frame(maxWidth: .infinity)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(placeholderColor)
                .frame(width: 86, height: 11)
        }
        .padding(6)
        .biliCardSurface(cornerRadius: BiliRadius.card)
        .biliShimmer()
        .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct LiveRoomCardSkeletonView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var placeholderColor: Color {
        (colorScheme == .dark ? Color.white : Color.black).opacity(colorScheme == .dark ? 0.075 : 0.065)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    BiliCoverPlaceholderView(systemImage: "dot.radiowaves.left.and.right", showShimmer: false)
                }
                .biliConcentricClip(fallbackRadius: BiliRadius.thumb)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(placeholderColor)
                .frame(height: 13)
                .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                Circle()
                    .fill(placeholderColor)
                    .frame(width: 18, height: 18)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(placeholderColor)
                    .frame(width: 92, height: 11)
            }
        }
        .padding(6)
        .biliCardSurface(cornerRadius: BiliRadius.card)
        .biliShimmer()
        .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct DynamicCardSkeletonView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var placeholderColor: Color {
        (colorScheme == .dark ? Color.white : Color.black).opacity(colorScheme == .dark ? 0.075 : 0.065)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            HStack(spacing: BiliSpacing.sm) {
                Circle()
                    .fill(placeholderColor)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(placeholderColor)
                        .frame(width: 96, height: 12)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(placeholderColor)
                        .frame(width: 130, height: 10)
                }
                Spacer()
            }

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(placeholderColor)
                .frame(height: 12)
                .frame(maxWidth: .infinity)

            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    BiliCoverPlaceholderView(systemImage: "tv", showShimmer: false)
                }
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

            HStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(placeholderColor)
                    .frame(width: 44, height: 10)
                Spacer()
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(placeholderColor)
                    .frame(width: 44, height: 10)
                Spacer()
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(placeholderColor)
                    .frame(width: 44, height: 10)
            }
            .padding(.top, 4)
        }
        .padding(BiliSpacing.md)
        .biliCardSurface(cornerRadius: BiliRadius.card)
        .biliShimmer()
        .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct VideoCardGridView: View {
    let items: [VideoCardItem]
    var actionHandlers: VideoCardActionHandlers? = nil

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
            ForEach(items) { item in
                NavigationLink(value: item) {
                    VideoCardView(item: item, actionHandlers: actionHandlers)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(BiliSpacing.md)
    }
}

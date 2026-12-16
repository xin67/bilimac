import AppKit
import SwiftUI
import BiliAPI
import BiliDesign

/// Shared coordinate space name kept for reference; frame measurements use `.global`
/// because macOS `NavigationStack` hosts pushed destinations in separate AppKit containers
/// where outer `.coordinateSpace(name:)` values do not propagate reliably.
/// Non-reactive reference box that holds a weak pointer to a card cover's AppKit view.
/// Measuring the frame only on click (instead of `.onGeometryChange` on every scroll tick)
/// eliminates 24+ per-frame `@State` invalidations and keeps home-feed scrolling 100% linear.
@MainActor
final class CoverFrameAnchorBox {
    weak var view: NSView?

    /// Converts the cover view's current bounds into SwiftUI `.global` (top-left window) coordinates.
    func currentGlobalRect() -> CGRect {
        guard let view, let window = view.window else { return .zero }
        let rectInWindow = view.convert(view.bounds, to: nil)
        let contentHeight = window.contentView?.bounds.height ?? window.frame.height
        let topY = contentHeight - rectInWindow.maxY
        return CGRect(
            x: rectInWindow.minX,
            y: topY,
            width: rectInWindow.width,
            height: rectInWindow.height
        )
    }
}

/// Zero-overhead AppKit anchor view used by `VideoCardView` to capture the cover's on-screen
/// frame strictly on click with zero callbacks during scrolling.
struct HeroCoverFrameAnchorView: NSViewRepresentable {
    let box: CoverFrameAnchorBox

    func makeNSView(context: Context) -> AnchorNSView {
        let view = AnchorNSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: AnchorNSView, context: Context) {
        box.view = nsView
    }

    final class AnchorNSView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

@MainActor
@Observable
final class VideoHeroTransitionCoordinator {
    enum Phase: Equatable {
        case source
        case expanded
        case fadingOut
    }

    struct ActiveTransition: Identifiable, Equatable {
        let id = UUID()
        let item: VideoCardItem
        /// Global screen-space frame of the clicked cover card.
        let sourceGlobalRect: CGRect
        /// Global screen-space frame of the destination player stage.
        var targetGlobalRect: CGRect
        var phase: Phase = .source
    }

    var activeTransition: ActiveTransition?
    /// Global frame of the `VideoHeroTransitionOverlay` container (`NavigationStack` detail area).
    var detailStageGlobalFrame: CGRect = .zero

    private var animationTask: Task<Void, Never>?

    var isAnimating: Bool {
        activeTransition != nil
    }

    /// Launches a seamless cover-to-player hero zoom transition while immediately pushing
    /// the destination `VideoDetailView` underneath so stream loading starts with zero delay.
    func beginOpen(
        item: VideoCardItem,
        sourceGlobalRect: CGRect,
        reduceMotion: Bool,
        pushDestination: @escaping () -> Void
    ) {
        animationTask?.cancel()
        animationTask = nil

        guard !reduceMotion,
              sourceGlobalRect.width > 20,
              sourceGlobalRect.height > 20,
              detailStageGlobalFrame.width > 240,
              detailStageGlobalFrame.height > 200 else {
            activeTransition = nil
            pushDestination()
            return
        }

        let estimatedLocal = estimatePlayerStageLocalRect(in: detailStageGlobalFrame.size)
        let estimatedGlobal = estimatedLocal.offsetBy(
            dx: detailStageGlobalFrame.minX,
            dy: detailStageGlobalFrame.minY
        )
        let transition = ActiveTransition(
            item: item,
            sourceGlobalRect: sourceGlobalRect,
            targetGlobalRect: estimatedGlobal,
            phase: .source
        )
        let transitionID = transition.id
        activeTransition = transition

        // Push destination immediately without default cross-fade so the hero layer drives the motion.
        var noAnim = Transaction()
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
            pushDestination()
        }

        animationTask = Task { [weak self] in
            // Allow one render pass for VideoDetailView to mount and report its exact stage rect.
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled, let self, self.activeTransition?.id == transitionID else { return }

            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                self.activeTransition?.phase = .expanded
            }

            try? await Task.sleep(for: .milliseconds(340))
            guard !Task.isCancelled, self.activeTransition?.id == transitionID else { return }

            withAnimation(.easeOut(duration: 0.18)) {
                self.activeTransition?.phase = .fadingOut
            }

            try? await Task.sleep(for: .milliseconds(190))
            guard !Task.isCancelled, self.activeTransition?.id == transitionID else { return }
            self.activeTransition = nil
        }
    }

    /// Refines the target rect with the exact player stage `.global` frame measured by `VideoDetailView`.
    func updateMeasuredPlayerStageGlobalRect(_ rect: CGRect) {
        guard rect.width > 120, rect.height > 80 else { return }
        guard var current = activeTransition else { return }
        if abs(current.targetGlobalRect.minX - rect.minX) > 1
            || abs(current.targetGlobalRect.minY - rect.minY) > 1
            || abs(current.targetGlobalRect.width - rect.width) > 1
            || abs(current.targetGlobalRect.height - rect.height) > 1 {
            current.targetGlobalRect = rect
            activeTransition = current
        }
    }

    func cancel() {
        animationTask?.cancel()
        animationTask = nil
        activeTransition = nil
    }

    /// Mirrors `VideoDetailResponsiveSplitLayout` + `VideoStageDeclarativeColumnLayout`
    /// so the hero starts moving toward the exact player stage position on frame 1.
    private func estimatePlayerStageLocalRect(in stageSize: CGSize) -> CGRect {
        let handleWidth: CGFloat = 8
        let minPrimaryWidth: CGFloat = 440
        let minInspectorWidth: CGFloat = 260
        let maxInspectorWidth: CGFloat = 600
        let storedInspector = UserDefaults.standard.double(forKey: "bilimac.videoInspectorWidth.v2")
        let desiredInspectorWidth = CGFloat(storedInspector > 0 ? storedInspector : 320)

        let available = max(0, stageSize.width - handleWidth)
        let clampedMaxInspector = min(maxInspectorWidth, max(minInspectorWidth, available - minPrimaryWidth))
        let effectiveInspectorWidth: CGFloat
        if available < minPrimaryWidth + minInspectorWidth {
            effectiveInspectorWidth = max(220, min(desiredInspectorWidth, available * 0.42))
        } else {
            effectiveInspectorWidth = min(clampedMaxInspector, max(minInspectorWidth, desiredInspectorWidth))
        }
        let primaryWidth = max(240, available - effectiveInspectorWidth)

        let horizontalPadding: CGFloat = 6
        let topPadding: CGFloat = 4
        let playerWidth = max(200, primaryWidth - horizontalPadding * 2)
        let ideal16x9Height = playerWidth / (16.0 / 9.0)
        let maxAllowedHeight = max(240, stageSize.height * 0.85)
        let playerHeight = min(ideal16x9Height, maxAllowedHeight)
        let fittedPlayerWidth = min(playerWidth, playerHeight * (16.0 / 9.0))
        let playerX = (primaryWidth - fittedPlayerWidth) / 2.0
        let playerY = topPadding

        return CGRect(x: playerX, y: playerY, width: fittedPlayerWidth, height: playerHeight)
    }
}

/// Floating Liquid Glass-elevated cover image layer that smoothly morphs from the clicked
/// feed card cover to `VideoDetailView`'s 16:9 player stage.
struct VideoHeroTransitionOverlay: View {
    let coordinator: VideoHeroTransitionCoordinator

    var body: some View {
        if let transition = coordinator.activeTransition {
            let isExpanded = transition.phase != .source
            let globalRect = isExpanded ? transition.targetGlobalRect : transition.sourceGlobalRect
            let origin = coordinator.detailStageGlobalFrame.origin
            let rect = globalRect.offsetBy(dx: -origin.x, dy: -origin.y)
            let cornerRadius: CGFloat = isExpanded ? 10 : BiliRadius.card
            let overlayOpacity: Double = transition.phase == .fadingOut ? 0.0 : 1.0

            ZStack(alignment: .topLeading) {
                BiliCachedImage(urlString: transition.item.pic, contentMode: .fill) {
                    Color.black
                }
                .frame(width: max(1, rect.width), height: max(1, rect.height))
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(isExpanded ? 0.14 : 0.24), lineWidth: 0.75)
                }
                .shadow(
                    color: .black.opacity(isExpanded ? 0.28 : 0.18),
                    radius: isExpanded ? 22 : 10,
                    y: isExpanded ? 8 : 4
                )
                .position(x: rect.midX, y: rect.midY)
                .opacity(overlayOpacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .zIndex(999)
        }
    }
}

/// Feed grid cell wrapper that captures the exact 16:9 cover frame ONLY when clicked
/// (zero scroll-time geometry callbacks or `@State` churn).
struct FeedHeroVideoCardCell: View {
    let item: VideoCardItem
    var rankNumber: Int? = nil
    var actionHandlers: VideoCardActionHandlers? = nil
    var onOpenVideo: ((VideoCardItem, CGRect) -> Void)? = nil

    @State private var anchorBox = CoverFrameAnchorBox()

    var body: some View {
        if let onOpenVideo {
            Button {
                onOpenVideo(item, anchorBox.currentGlobalRect())
            } label: {
                VideoCardView(
                    item: item,
                    rankNumber: rankNumber,
                    actionHandlers: actionHandlers,
                    coverAnchorBox: anchorBox
                )
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: item) {
                VideoCardView(
                    item: item,
                    rankNumber: rankNumber,
                    actionHandlers: actionHandlers
                )
            }
            .buttonStyle(.plain)
        }
    }
}

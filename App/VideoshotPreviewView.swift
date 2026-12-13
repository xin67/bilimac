import AppKit
import CoreGraphics
import Observation
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

@MainActor
@Observable
final class VideoshotPreviewController {
    private(set) var shotInfo: VideoShotInfo?
    private(set) var sheetRevision: Int = 0

    @ObservationIgnored private var cachedSheets: [Int: CGImage] = [:]
    @ObservationIgnored private var inFlightSheets: Set<Int> = []
    @ObservationIgnored private var fetchTasks: [Int: Task<Void, Never>] = [:]

    var isAvailable: Bool {
        guard let shotInfo else { return false }
        return !shotInfo.images.isEmpty
    }

    func configure(with info: VideoShotInfo) {
        reset()
        shotInfo = info
        if !info.images.isEmpty {
            prefetchSheet(index: 0)
        }
    }

    func reset() {
        for task in fetchTasks.values {
            task.cancel()
        }
        fetchTasks.removeAll()
        inFlightSheets.removeAll()
        cachedSheets.removeAll()
        shotInfo = nil
        sheetRevision &+= 1
    }

    func thumbnailImage(at seconds: Double, duration: Double) -> NSImage? {
        guard let resolved = resolveCell(at: seconds, duration: duration) else {
            return nil
        }

        guard let sheet = cachedSheets[resolved.sheetIndex] else {
            prefetchSheet(index: resolved.sheetIndex)
            return nil
        }

        let boundedRect = resolved.pixelRect.intersection(
            CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        )
        guard !boundedRect.isNull,
              boundedRect.width >= 1,
              boundedRect.height >= 1,
              let cropped = sheet.cropping(to: boundedRect) else {
            return nil
        }

        return NSImage(
            cgImage: cropped,
            size: NSSize(width: cropped.width, height: cropped.height)
        )
    }

    private struct ResolvedCell {
        let sheetIndex: Int
        let pixelRect: CGRect
    }

    private func resolveCell(at seconds: Double, duration: Double) -> ResolvedCell? {
        guard let info = shotInfo, !info.images.isEmpty else { return nil }

        let safeSeconds = max(0, seconds)
        let perSheet = max(1, info.imgXLen * info.imgYLen)
        let maxFrames = info.images.count * perSheet

        let frameIndex: Int
        if !info.indices.isEmpty {
            frameIndex = binarySearchFrameIndex(in: info.indices, targetSeconds: safeSeconds)
        } else if duration > 0 {
            let ratio = min(1.0, max(0.0, safeSeconds / duration))
            frameIndex = Int((ratio * Double(max(0, maxFrames - 1))).rounded())
        } else {
            frameIndex = 0
        }

        let clampedFrame = min(max(0, frameIndex), max(0, maxFrames - 1))
        let sheetIndex = clampedFrame / perSheet
        guard sheetIndex >= 0, sheetIndex < info.images.count else { return nil }

        let localIndex = clampedFrame % perSheet
        let col = localIndex % info.imgXLen
        let row = localIndex / info.imgXLen

        let rect = CGRect(
            x: col * info.imgXSize,
            y: row * info.imgYSize,
            width: info.imgXSize,
            height: info.imgYSize
        )
        return ResolvedCell(sheetIndex: sheetIndex, pixelRect: rect)
    }

    private func binarySearchFrameIndex(in indices: [Int], targetSeconds: Double) -> Int {
        var low = 0
        var high = indices.count - 1
        var best = 0
        while low <= high {
            let mid = low + (high - low) / 2
            if Double(indices[mid]) <= targetSeconds {
                best = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    private func prefetchSheet(index: Int) {
        guard let info = shotInfo,
              index >= 0,
              index < info.images.count,
              cachedSheets[index] == nil,
              !inFlightSheets.contains(index),
              let url = URL(string: info.images[index]) else {
            return
        }

        inFlightSheets.insert(index)
        fetchTasks[index] = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.inFlightSheets.remove(index)
                    self?.fetchTasks[index] = nil
                }
            }

            var request = URLRequest(url: url)
            request.setValue(BiliHost.web, forHTTPHeaderField: "Referer")
            request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return
                }
                guard let nsImage = NSImage(data: data),
                      let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    return
                }

                await MainActor.run { [weak self] in
                    guard let self, self.shotInfo?.images.indices.contains(index) == true else { return }
                    self.cachedSheets[index] = cgImage
                    self.sheetRevision &+= 1
                }
            } catch {
                // Ignore transient thumbnail sprite load failures
            }
        }
    }
}

struct VideoshotPreviewCard: View {
    let image: NSImage?
    let timeSeconds: Double
    let isLoading: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(16 / 9, contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.black.opacity(0.45))
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: "film")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .frame(width: 176, height: 99)
            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

            Text(BiliDurationParser.format(Int(timeSeconds.rounded())))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.bottom, 2)
        }
        .padding(6)
        .biliGlass(.clear, in: RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
        .allowsHitTesting(false)
    }
}

struct PlaybackScrubBarView: View {
    let currentTime: Double
    let duration: Double
    let isPlaying: Bool
    let sponsorSegments: [SponsorSegment]
    let videoshotController: VideoshotPreviewController
    let onTogglePlayPause: () -> Void
    let onSeek: (Double) -> Void

    @State private var hoverRatio: Double?
    @State private var dragRatio: Double?

    private var activePreviewRatio: Double? {
        dragRatio ?? hoverRatio
    }

    private var displayedRatio: Double {
        if let dragRatio {
            return dragRatio
        }
        guard duration > 0 else { return 0 }
        return min(1, max(0, currentTime / duration))
    }

    private var displayedTime: Double {
        if let dragRatio {
            return dragRatio * max(0, duration)
        }
        return currentTime
    }

    var body: some View {
        HStack(spacing: BiliSpacing.sm) {
            Button(action: onTogglePlayPause) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.callout)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            Text(BiliDurationParser.format(Int(displayedTime.rounded())))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 42, alignment: .trailing)

            GeometryReader { geometry in
                let trackWidth = max(1, geometry.size.width)
                let trackHeight: CGFloat = activePreviewRatio == nil ? 5 : 7

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.14))
                        .frame(height: trackHeight)

                    if duration > 0 {
                        ForEach(sponsorSegments) { segment in
                            let startFrac = min(1, max(0, segment.startTime / duration))
                            let endFrac = min(1, max(startFrac, segment.endTime / duration))
                            let segWidth = max(2, (endFrac - startFrac) * trackWidth)
                            Capsule()
                                .fill(Color.orange.opacity(0.8))
                                .frame(width: segWidth, height: trackHeight)
                                .offset(x: startFrac * trackWidth)
                        }
                    }

                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: displayedRatio * trackWidth, height: trackHeight)

                    if let previewRatio = activePreviewRatio {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 12, height: 12)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            .offset(x: max(0, min(trackWidth - 12, previewRatio * trackWidth - 6)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(location):
                        guard duration > 0 else {
                            hoverRatio = nil
                            return
                        }
                        hoverRatio = min(1, max(0, location.x / trackWidth))
                    case .ended:
                        hoverRatio = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            dragRatio = min(1, max(0, value.location.x / trackWidth))
                        }
                        .onEnded { value in
                            guard duration > 0 else {
                                dragRatio = nil
                                return
                            }
                            let finalRatio = min(1, max(0, value.location.x / trackWidth))
                            dragRatio = nil
                            onSeek(finalRatio * duration)
                        }
                )
                .overlay(alignment: .topLeading) {
                    if let previewRatio = activePreviewRatio, duration > 0 {
                        let previewTime = previewRatio * duration
                        let _ = videoshotController.sheetRevision
                        let previewImage = videoshotController.thumbnailImage(
                            at: previewTime,
                            duration: duration
                        )
                        let cardWidth: CGFloat = 188
                        let desiredCenter = previewRatio * trackWidth
                        let clampedX = min(
                            max(0, trackWidth - cardWidth),
                            max(0, desiredCenter - cardWidth / 2)
                        )

                        VideoshotPreviewCard(
                            image: previewImage,
                            timeSeconds: previewTime,
                            isLoading: videoshotController.isAvailable && previewImage == nil
                        )
                        .offset(x: clampedX, y: -138)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                    }
                }
                .animation(.easeOut(duration: 0.12), value: activePreviewRatio != nil)
            }
            .frame(height: 24)

            Text(BiliDurationParser.format(Int(max(0, duration).rounded())))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 42, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .biliGlass(.regular, in: Capsule())
    }
}

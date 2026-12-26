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

    @ObservationIgnored private var generation: UInt64 = 0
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
        generation &+= 1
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
        guard let info = shotInfo,
              !info.images.isEmpty,
              info.imgXLen > 0,
              info.imgYLen > 0,
              info.imgXSize > 0,
              info.imgYSize > 0 else {
            return nil
        }

        let safeSeconds = max(0, seconds)
        let perSheet = info.imgXLen * info.imgYLen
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

        let gen = generation
        inFlightSheets.insert(index)
        fetchTasks[index] = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == gen else { return }
                    self.inFlightSheets.remove(index)
                    self.fetchTasks[index] = nil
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
                    guard let self, self.generation == gen, self.shotInfo?.images.indices.contains(index) == true else { return }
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

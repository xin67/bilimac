import Foundation
import Observation
import SwiftUI

public struct BiliToastMessage: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let text: String
    public let systemImage: String

    public init(id: UUID = UUID(), text: String, systemImage: String = "checkmark.circle.fill") {
        self.id = id
        self.text = text
        self.systemImage = systemImage
    }
}

@MainActor
@Observable
public final class BiliToastCenter {
    public private(set) var currentMessage: BiliToastMessage?
    private var dismissTask: Task<Void, Never>?

    public init() {}

    public func show(
        _ text: String,
        systemImage: String = "checkmark.circle.fill",
        duration: Duration = .seconds(2.4)
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        dismissTask?.cancel()
        let next = BiliToastMessage(text: trimmed, systemImage: systemImage)
        withAnimation(.snappy(duration: 0.28)) {
            currentMessage = next
        }

        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, self.currentMessage?.id == next.id else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                self.currentMessage = nil
            }
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        withAnimation(.easeOut(duration: 0.18)) {
            currentMessage = nil
        }
    }
}

private struct BiliToastHostModifier: ViewModifier {
    let center: BiliToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message = center.currentMessage {
                    HStack(spacing: 8) {
                        Image(systemName: message.systemImage)
                            .font(.system(size: 13, weight: .semibold))
                            .symbolRenderingMode(.multicolor)
                            .symbolEffect(.bounce, value: reduceMotion ? nil : message.id)
                        Text(message.text)
                            .biliFont(.controlLabel)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .biliGlass(.regular, in: Capsule())
                    .biliGlassTransition(.materialize)
                    .padding(.top, 10)
                    .padding(.horizontal, 24)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                }
            }
    }
}

public extension View {
    func biliToastHost(center: BiliToastCenter) -> some View {
        modifier(BiliToastHostModifier(center: center))
    }
}

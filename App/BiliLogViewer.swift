import AppKit
import BiliDesign
import Foundation
import Observation
import SwiftUI

struct BiliLogEntry: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let level: String
    let category: String
    let message: String
}

@MainActor
@Observable
final class BiliLogStore {
    static let shared = BiliLogStore()
    private(set) var entries: [BiliLogEntry] = []
    private let maxEntries = 500

    func record(level: String = "INFO", category: String, message: String) {
        let safeMessage = Self.redactSensitive(message)
        entries.append(BiliLogEntry(timestamp: Date(), level: level, category: category, message: safeMessage))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
    }

    func exportPlainText() -> String {
        let formatter = ISO8601DateFormatter()
        return entries.map {
            "[\(formatter.string(from: $0.timestamp))] [\($0.level)] [\($0.category)] \($0.message)"
        }.joined(separator: "\n")
    }

    static func redactSensitive(_ input: String) -> String {
        var text = input
        let sensitiveKeys = ["sessdata", "bili_jct", "access_key", "refresh_token", "csrf"]
        for key in sensitiveKeys {
            let pattern = "(?i)(\(key)=)([^&\\s;\"]+)"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = text as NSString
                text = regex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "$1[REDACTED]"
                )
            }
        }
        return text
    }
}

struct LogViewerSheetView: View {
    @Bindable var logStore: BiliLogStore
    @Environment(\.dismiss) private var dismiss
    @State private var copiedFeedback = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("运行与诊断日志（已自动脱敏）")
                        .font(.title3.bold())
                    Text("共 \(logStore.entries.count) 条记录，自动屏蔽敏感凭据字段")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(copiedFeedback ? "已复制" : "复制全部") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(logStore.exportPlainText(), forType: .string)
                    copiedFeedback = true
                }
                Button("清空", role: .destructive) {
                    logStore.clear()
                }
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)

            Divider()

            if logStore.entries.isEmpty {
                ContentUnavailableView("暂无日志记录", systemImage: "doc.text.magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(logStore.entries.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("[\(entry.level)] \(entry.category)")
                                .font(.caption.monospaced().bold())
                                .foregroundStyle(entry.level == "ERROR" ? .red : BiliPalette.biliPink)
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.message)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(minWidth: 680, minHeight: 460)
    }
}

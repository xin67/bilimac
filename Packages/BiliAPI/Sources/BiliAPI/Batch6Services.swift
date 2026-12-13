import Foundation

// MARK: - 1. 评论一键翻译服务

public struct CommentTranslationResult: Equatable, Sendable {
    public let originalText: String
    public let translatedText: String
    public let detectedSourceLanguage: String
    public let targetLanguage: String

    public init(
        originalText: String,
        translatedText: String,
        detectedSourceLanguage: String,
        targetLanguage: String
    ) {
        self.originalText = originalText
        self.translatedText = translatedText
        self.detectedSourceLanguage = detectedSourceLanguage
        self.targetLanguage = targetLanguage
    }
}

public struct CommentTranslateService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func translate(
        text: String,
        targetLanguage: String = "zh-CN"
    ) async throws -> CommentTranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "待翻译文本不能为空")
        }

        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: targetLanguage),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: trimmed),
        ]
        guard let url = components?.url else {
            throw BiliAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw BiliAPIError.httpStatus(status)
        }

        return try Self.parseGoogleTranslateResponse(
            data,
            originalText: trimmed,
            targetLanguage: targetLanguage
        )
    }

    public static func parseGoogleTranslateResponse(
        _ data: Data,
        originalText: String,
        targetLanguage: String
    ) throws -> CommentTranslationResult {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [Any] else {
            throw BiliAPIError.decodingFailed("无法解析翻译接口返回结构")
        }

        var translatedChunks: [String] = []
        for entry in segments {
            if let pair = entry as? [Any], let chunk = pair.first as? String {
                translatedChunks.append(chunk)
            }
        }

        let translated = translatedChunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translated.isEmpty else {
            throw BiliAPIError.decodingFailed("翻译结果为空")
        }

        let detectedLang: String
        if root.count > 2, let lang = root[2] as? String, !lang.isEmpty {
            detectedLang = lang
        } else {
            detectedLang = "auto"
        }

        return CommentTranslationResult(
            originalText: originalText,
            translatedText: translated,
            detectedSourceLanguage: detectedLang,
            targetLanguage: targetLanguage
        )
    }
}

// MARK: - 2. 离线弹幕 XML 与 WebVTT 字幕本地化格式器

public enum OfflineMediaAssetFormatter {
    public static func formatDanmakuXML(_ items: [DanmakuItem], cid: Int64 = 0) -> String {
        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<i>",
            "  <chatserver>chat.bilibili.com</chatserver>",
            "  <chatid>\(cid)</chatid>",
            "  <mission>0</mission>",
            "  <maxlimit>\(max(items.count, 1000))</maxlimit>",
            "  <state>0</state>",
        ]
        lines.reserveCapacity(items.count + 8)

        for item in items {
            let modeInt: Int
            switch item.mode {
            case .scroll:
                modeInt = 1
            case .bottom:
                modeInt = 4
            case .top:
                modeInt = 5
            case .reverse:
                modeInt = 6
            case .other(let raw):
                modeInt = raw
            }

            let secondsStr = String(format: "%.3f", item.progressSeconds)
            let pAttr = "\(secondsStr),\(modeInt),\(item.fontSize),\(item.colorRGB),\(item.ctime),0,\(escapeXML(item.midHash)),\(item.id)"
            lines.append("  <d p=\"\(pAttr)\">\(escapeXML(item.content))</d>")
        }

        lines.append("</i>")
        return lines.joined(separator: "\n")
    }

    public static func parseDanmakuXML(_ text: String) -> [DanmakuItem] {
        let pattern = "<d\\s+p=\"([^\"]+)\"[^>]*>([\\s\\S]*?)</d>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return []
        }

        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        var items: [DanmakuItem] = []
        items.reserveCapacity(matches.count)

        for (index, match) in matches.enumerated() {
            guard match.numberOfRanges >= 3,
                  let pRange = Range(match.range(at: 1), in: text),
                  let contentRange = Range(match.range(at: 2), in: text) else {
                continue
            }

            let fields = text[pRange].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4,
                  let seconds = Double(fields[0].trimmingCharacters(in: .whitespaces)) else {
                continue
            }

            let content = unescapeXML(String(text[contentRange]))
            guard !content.isEmpty else { continue }

            let modeRaw = Int(fields[1].trimmingCharacters(in: .whitespaces)) ?? 1
            let mode: DanmakuMode
            switch modeRaw {
            case 1, 2, 3:
                mode = .scroll
            case 4:
                mode = .bottom
            case 5:
                mode = .top
            case 6:
                mode = .reverse
            default:
                mode = .other(modeRaw)
            }

            let fontSize = Int(fields[2].trimmingCharacters(in: .whitespaces)) ?? 25
            let colorRGB = UInt32(fields[3].trimmingCharacters(in: .whitespaces)) ?? 0xFFFFFF
            let ctime = fields.count > 4 ? (Int64(fields[4].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
            let midHash = fields.count > 6 ? unescapeXML(fields[6]) : ""
            let id = fields.count > 7
                ? (Int64(fields[7].trimmingCharacters(in: .whitespaces)) ?? Int64(index + 1))
                : Int64(index + 1)

            items.append(
                DanmakuItem(
                    id: id,
                    progressMs: max(0, Int((seconds * 1000.0).rounded())),
                    mode: mode,
                    fontSize: fontSize,
                    colorRGB: colorRGB,
                    content: content,
                    ctime: ctime,
                    midHash: midHash
                )
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.progressMs != rhs.progressMs {
                return lhs.progressMs < rhs.progressMs
            }
            return lhs.id < rhs.id
        }
    }

    public static func formatWebVTT(_ cues: [SubtitleCue]) -> String {
        var blocks: [String] = ["WEBVTT"]
        blocks.reserveCapacity(cues.count + 1)

        for (index, cue) in cues.enumerated() {
            let start = formatVTTTimestamp(cue.from)
            let end = formatVTTTimestamp(max(cue.from, cue.to))
            let cleaned = cue.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            blocks.append("\(index + 1)\n\(start) --> \(end)\n\(cleaned)")
        }

        return blocks.joined(separator: "\n\n") + "\n"
    }

    public static func parseWebVTT(_ text: String) -> [SubtitleCue] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let arrowIndex = lines.firstIndex(where: { $0.contains("-->") }) else {
                continue
            }
            let parts = lines[arrowIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseVTTTimestamp(parts[0]),
                  let end = parseVTTTimestamp(parts[1]) else {
                continue
            }
            let content = lines.dropFirst(arrowIndex + 1).joined(separator: "\n")
            guard !content.isEmpty else { continue }
            cues.append(SubtitleCue(id: cues.count, from: start, to: end, content: content))
        }

        return cues
    }

    private static func formatVTTTimestamp(_ seconds: Double) -> String {
        let totalMs = max(0, Int((seconds * 1000.0).rounded()))
        let hours = totalMs / 3_600_000
        let minutes = (totalMs % 3_600_000) / 60_000
        let secs = (totalMs % 60_000) / 1000
        let ms = totalMs % 1000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, secs, ms)
    }

    private static func parseVTTTimestamp(_ raw: String) -> Double? {
        let token = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: " ")
            .first ?? ""
        let parts = token.components(separatedBy: ":")
        if parts.count == 3,
           let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
            return h * 3600 + m * 60 + s
        }
        if parts.count == 2,
           let m = Double(parts[0]), let s = Double(parts[1]) {
            return m * 60 + s
        }
        return nil
    }

    private static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func unescapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

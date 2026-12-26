import Foundation

enum BiliDeepLinkTarget: Equatable, Sendable {
    case video(bvid: String?, aid: Int64?)
    case pgc(seasonId: Int64?, epId: Int64?)
    case live(roomId: Int64)
    case space(mid: Int64)
    case article(cvId: Int64)
    case audio(auId: Int64)
    case search(keyword: String)
    case web(URL)
}

enum BiliURLRouter {
    /// 支持输入完整链接、自定义协议或直接输入 BV / av / ep / ss / cv / au 号。
    static func parseNormalized(_ input: String) -> BiliDeepLinkTarget? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let bv = firstMatch(pattern: #"BV[0-9A-Za-z]{10}"#, in: trimmed) {
            return .video(bvid: bv, aid: nil)
        }
        if let avStr = firstMatch(pattern: #"(?i)\bav(\d+)"#, in: trimmed, group: 1), let aid = Int64(avStr) {
            return .video(bvid: nil, aid: aid)
        }
        if let epStr = firstMatch(pattern: #"(?i)\bep(\d+)"#, in: trimmed, group: 1), let epId = Int64(epStr) {
            return .pgc(seasonId: nil, epId: epId)
        }
        if let ssStr = firstMatch(pattern: #"(?i)\bss(\d+)"#, in: trimmed, group: 1), let ssId = Int64(ssStr) {
            return .pgc(seasonId: ssId, epId: nil)
        }
        if let cvStr = firstMatch(pattern: #"(?i)\bcv(\d+)"#, in: trimmed, group: 1), let cvId = Int64(cvStr) {
            return .article(cvId: cvId)
        }
        if let auStr = firstMatch(pattern: #"(?i)\bau(\d+)"#, in: trimmed, group: 1), let auId = Int64(auStr) {
            return .audio(auId: auId)
        }
        if let url = URL(string: trimmed) {
            let host = (url.host ?? "").lowercased()
            let comps = url.pathComponents.filter { $0 != "/" }
            if host.hasPrefix("live."), let first = comps.first, let roomId = Int64(first) {
                return .live(roomId: roomId)
            }
            if host.hasPrefix("space."), let first = comps.first, let mid = Int64(first) {
                return .space(mid: mid)
            }
            if url.scheme?.lowercased() == "bilibili" {
                if host == "live", let first = comps.first, let roomId = Int64(first) {
                    return .live(roomId: roomId)
                }
                if host == "space", let first = comps.first, let mid = Int64(first) {
                    return .space(mid: mid)
                }
            }
            if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                if scheme == "http",
                   var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    comps.scheme = "https"
                    if let upgraded = comps.url {
                        return .web(upgraded)
                    }
                }
                return .web(url)
            }
        }
        return .search(keyword: trimmed)
    }

    private static func firstMatch(pattern: String, in text: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              group < match.numberOfRanges else { return nil }
        let range = match.range(at: group)
        guard range.location != NSNotFound else { return nil }
        return ns.substring(with: range)
    }
}

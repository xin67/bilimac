import Foundation

/// Video CDN selection and rewriting strategy, aligned with PiliPlus's CDN optimization
/// (`video_utils.dart` & `cdn_type.dart`) to avoid throttled `mcdn`/`pcdn`/`szbdyd.com` edges.
public enum BiliCDNStrategy: String, Sendable, Equatable {
    case auto
    case primary
    case backupFirst
    case backupLast
    case mirrorAli
    case mirrorCos
    case mirrorHw
    case mirrorAkamai
    case mirrorAliOv
    case mirrorCosOv

    /// Preferred upos mirror hostname when a specific mirror strategy is selected.
    public var preferredMirrorHost: String? {
        switch self {
        case .mirrorAli: return "upos-sz-mirrorali.bilivideo.com"
        case .mirrorCos: return "upos-sz-mirrorcos.bilivideo.com"
        case .mirrorHw: return "upos-sz-mirrorhw.bilivideo.com"
        case .mirrorAkamai: return "upos-hz-mirrorakam.akamaized.net"
        case .mirrorAliOv: return "upos-sz-mirroraliov.bilivideo.com"
        case .mirrorCosOv: return "upos-sz-mirrorcosov.bilivideo.com"
        case .auto, .primary, .backupFirst, .backupLast: return nil
        }
    }
}

/// Resolves, ranks, and rewrites Bilibili DASH/MP4 stream URLs to prioritize fast `upos` CDN mirrors
/// and demote throttled `mcdn`, `pcdn`, `szbdyd.com`, and `302` redirect edges to fallback positions.
public enum BiliCDNResolver {
    /// Reliable Bilibili upos mirror hosts used for rewriting slow PCDN/MCDN edges.
    public static let defaultFastMirrors: [String] = [
        "upos-sz-mirrorcos.bilivideo.com",
        "upos-sz-mirrorali.bilivideo.com",
        "upos-sz-mirrorhw.bilivideo.com",
    ]

    /// Returns `true` if the URL points to a known throttled MCDN, PCDN, `szbdyd.com`, or 302 bcache edge.
    public static func isSlowOrPCDNHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        let abs = url.absoluteString.lowercased()

        if abs.contains("os=mcdn") || abs.contains("os=pcdn") {
            return true
        }
        if host.contains(".mcdn.bilivideo.") || host.contains("szbdyd.com") || host.contains("pcdn") {
            return true
        }
        if host.hasPrefix("upos-") && host.contains("-302") {
            return true
        }
        if host.contains("bcache") {
            return true
        }
        // Raw IP literal serving `/v1/resource/...` (PCDN / MCDN TF edge)
        if isIPv4Host(host) && url.path.lowercased().contains("/resource") {
            return true
        }
        return false
    }

    /// Returns `true` if the URL uses Bilibili's standard `/upgcxcode/` object path that supports mirror host swapping.
    public static func supportsMirrorHostRewrite(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let isBiliEdge = host.hasSuffix(".bilivideo.com")
            || host.hasSuffix(".bilivideo.cn")
            || host.hasSuffix(".bilivideo.net")
            || host.hasSuffix(".akamaized.net")
        return isBiliEdge && url.path.contains("/upgcxcode/")
    }

    /// Validates that a rewritten CDN host belongs to Bilibili's trusted CDN domain suffixes.
    private static func isTrustedCDNHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
            return false
        }
        return host.hasSuffix(".bilivideo.com")
            || host.hasSuffix(".bilivideo.cn")
            || host.hasSuffix(".bilivideo.net")
            || host.hasSuffix(".akamaized.net")
            || host.hasSuffix(".hdslb.com")
            || host.hasSuffix(".biliapi.net")
    }

    /// Rewrites a `szbdyd.com` PCDN URL using its `xy_usource` query parameter (matching PiliPlus) or fallback mirror.
    public static func rewriteSZBDYD(_ url: URL, fallbackHost: String = "upos-sz-mirrorcos.bilivideo.com") -> URL? {
        guard let host = url.host?.lowercased(),
              host == "szbdyd.com" || host.hasSuffix(".szbdyd.com") else {
            return nil
        }
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let usource = comps.queryItems?.first(where: { $0.name == "xy_usource" })?.value
        let targetHost = (usource.map(isTrustedCDNHost) == true) ? usource! : fallbackHost
        comps.scheme = "https"
        comps.host = targetHost
        comps.port = nil
        return comps.url
    }

    /// Rewrites an eligible `/upgcxcode/` URL to the specified mirror host.
    public static func rewriteHost(_ url: URL, to targetHost: String) -> URL? {
        guard supportsMirrorHostRewrite(url) else { return nil }
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        if comps.host?.lowercased() == targetHost.lowercased() {
            return url
        }
        comps.scheme = "https"
        comps.host = targetHost
        comps.port = nil
        return comps.url
    }

    /// Resolves and orders stream URLs according to the user's `BiliCDNStrategy`.
    /// Always retains original URLs as fallbacks so playback remains resilient if a mirror rejects a token.
    public static func resolveStreamURLs(
        base: String,
        backups: [String],
        strategy: BiliCDNStrategy
    ) -> [URL] {
        let rawBase: [URL] = normalizeURL(base).map { [$0] } ?? []
        let rawBackups: [URL] = backups.compactMap(normalizeURL)

        let orderedRaw: [URL]
        switch strategy {
        case .auto, .primary, .mirrorAli, .mirrorCos, .mirrorHw, .mirrorAkamai, .mirrorAliOv, .mirrorCosOv:
            orderedRaw = rawBase + rawBackups
        case .backupFirst:
            orderedRaw = rawBackups + rawBase
        case .backupLast:
            orderedRaw = rawBackups.reversed() + rawBase
        }

        guard !orderedRaw.isEmpty else { return [] }

        // If user explicitly chose a specific mirror host, place rewritten mirror URLs first.
        if let targetMirror = strategy.preferredMirrorHost {
            var result: [URL] = []
            for url in orderedRaw {
                if let rewritten = rewriteSZBDYD(url, fallbackHost: targetMirror) {
                    result.append(rewritten)
                } else if let rewritten = rewriteHost(url, to: targetMirror) {
                    result.append(rewritten)
                }
            }
            let (fast, slow) = partitionBySpeed(orderedRaw)
            result.append(contentsOf: fast)
            result.append(contentsOf: slow)
            return deduplicate(result)
        }

        // For `.primary`, keep the exact base URL first unless it's `szbdyd.com`, then append fast backups.
        if strategy == .primary {
            var result: [URL] = []
            for url in orderedRaw {
                if let rewritten = rewriteSZBDYD(url) {
                    result.append(rewritten)
                }
                result.append(url)
            }
            return deduplicate(result)
        }

        // For `.auto`, `.backupFirst`, `.backupLast`:
        // 1. Put clean non-MCDN/PCDN URLs first (rewriting any `szbdyd.com` into a fast upos host).
        // 2. If we have an `/upgcxcode/` URL and the primary was slow/MCDN (or no clean upos host exists),
        //    synthesize fast mirror candidates ahead of MCDN/PCDN edges.
        // 3. Keep original MCDN/PCDN URLs at the end as guaranteed fallback.
        var fastCandidates: [URL] = []
        var slowFallbacks: [URL] = []

        for url in orderedRaw {
            if let rewritten = rewriteSZBDYD(url) {
                fastCandidates.append(rewritten)
                slowFallbacks.append(url)
            } else if isSlowOrPCDNHost(url) {
                slowFallbacks.append(url)
            } else {
                fastCandidates.append(url)
            }
        }

        // Prefer mirror upos hosts over generic/other non-mcdn hosts in `.auto` mode.
        if strategy == .auto {
            let mirrorFast = fastCandidates.filter { ($0.host?.lowercased().contains("mirror") ?? false) }
            let otherFast = fastCandidates.filter { !($0.host?.lowercased().contains("mirror") ?? false) }
            fastCandidates = mirrorFast + otherFast
        }

        // If no clean fast candidates exist, try rewriting any `/upgcxcode/` fallback onto fast mirrors.
        if fastCandidates.isEmpty, let seed = orderedRaw.first(where: supportsMirrorHostRewrite) {
            for mirror in defaultFastMirrors {
                if let rewritten = rewriteHost(seed, to: mirror) {
                    fastCandidates.append(rewritten)
                }
            }
        } else if strategy == .auto,
                  fastCandidates.count == 1,
                  let seed = fastCandidates.first,
                  supportsMirrorHostRewrite(seed) {
            // Add one additional diverse mirror as fast failover before falling back to MCDN/PCDN.
            if let altMirror = defaultFastMirrors.first(where: { $0.lowercased() != seed.host?.lowercased() }),
               let rewritten = rewriteHost(seed, to: altMirror) {
                fastCandidates.append(rewritten)
            }
        }

        return deduplicate(fastCandidates + slowFallbacks)
    }

    private static func normalizeURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") {
            let upgraded = "https://" + trimmed.dropFirst("http://".count)
            if let url = URL(string: upgraded) {
                return url
            }
        }
        return URL(string: trimmed)
    }

    private static func partitionBySpeed(_ urls: [URL]) -> (fast: [URL], slow: [URL]) {
        var fast: [URL] = []
        var slow: [URL] = []
        for url in urls {
            if isSlowOrPCDNHost(url) {
                slow.append(url)
            } else {
                fast.append(url)
            }
        }
        return (fast, slow)
    }

    private static func deduplicate(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var unique: [URL] = []
        unique.reserveCapacity(urls.count)
        for url in urls {
            let key = url.absoluteString
            if seen.insert(key).inserted {
                unique.append(url)
            }
        }
        return unique
    }

    private static func isIPv4Host(_ host: String) -> Bool {
        let parts = host.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let num = Int(part), num >= 0 && num <= 255 else { return false }
            return true
        }
    }
}

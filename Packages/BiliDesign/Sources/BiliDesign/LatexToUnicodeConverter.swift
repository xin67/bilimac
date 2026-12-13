import Foundation

/// 将评论区或专栏中的行内/块级 LaTeX 公式（`$...$` / `$$...$$`）转换为可读的 Unicode 数学文本。
public enum LatexToUnicodeConverter {
    private static let greekAndSymbols: [(String, String)] = [
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
        ("\\epsilon", "ε"), ("\\varepsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"),
        ("\\theta", "θ"), ("\\iota", "ι"), ("\\kappa", "κ"), ("\\lambda", "λ"),
        ("\\mu", "μ"), ("\\nu", "ν"), ("\\xi", "ξ"), ("\\pi", "π"),
        ("\\rho", "ρ"), ("\\sigma", "σ"), ("\\tau", "τ"), ("\\upsilon", "υ"),
        ("\\phi", "φ"), ("\\varphi", "φ"), ("\\chi", "χ"), ("\\psi", "ψ"),
        ("\\omega", "ω"),
        ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
        ("\\Xi", "Ξ"), ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"),
        ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
        ("\\infty", "∞"), ("\\pm", "±"), ("\\mp", "∓"), ("\\times", "×"),
        ("\\div", "÷"), ("\\cdot", "·"), ("\\neq", "≠"), ("\\ne", "≠"),
        ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
        ("\\approx", "≈"), ("\\equiv", "≡"), ("\\sim", "∼"), ("\\propto", "∝"),
        ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\oint", "∮"),
        ("\\partial", "∂"), ("\\nabla", "∇"), ("\\forall", "∀"), ("\\exists", "∃"),
        ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"),
        ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"),
        ("\\rightarrow", "→"), ("\\to", "→"), ("\\leftarrow", "←"),
        ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\Leftrightarrow", "⇔"),
        ("\\iff", "⇔"), ("\\degree", "°"), ("\\circ", "∘"),
        ("\\ldots", "…"), ("\\cdots", "⋯"), ("\\angle", "∠"),
    ]

    private static let superscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ",
    ]

    private static let subscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "i": "ᵢ", "n": "ₙ", "o": "ₒ", "r": "ᵣ", "x": "ₓ",
    ]

    /// 自动检测并渲染文本中的 `$$...$$` 与 `$...$` 公式片段。
    public static func renderTextWithLatex(_ text: String) -> String {
        guard text.contains("$") else { return text }
        var output = text
        output = replacePattern(#"\$\$(.+?)\$\$"#, in: output) { convertExpression($0) }
        output = replacePattern(#"\$([^$\n]+?)\$"#, in: output) { convertExpression($0) }
        return output
    }

    /// 将单条 LaTeX 数学表达式转换为 Unicode 文本。
    public static func convertExpression(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // \frac{a}{b} -> (a)/(b)
        result = replacePattern(#"\\frac\{([^{}]+)\}\{([^{}]+)\}"#, in: result) { _ in result }
        if let fracRegex = try? NSRegularExpression(pattern: #"\\frac\{([^{}]+)\}\{([^{}]+)\}"#) {
            while true {
                let ns = result as NSString
                guard let match = fracRegex.firstMatch(in: result, range: NSRange(location: 0, length: ns.length)) else { break }
                let num = ns.substring(with: match.range(at: 1))
                let den = ns.substring(with: match.range(at: 2))
                result = ns.replacingCharacters(in: match.range, with: "(\(num))/(\(den))")
            }
        }

        // \sqrt{x} -> √(x)
        if let sqrtRegex = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#) {
            while true {
                let ns = result as NSString
                guard let match = sqrtRegex.firstMatch(in: result, range: NSRange(location: 0, length: ns.length)) else { break }
                let inner = ns.substring(with: match.range(at: 1))
                result = ns.replacingCharacters(in: match.range, with: "√(\(inner))")
            }
        }

        for (latex, unicode) in greekAndSymbols {
            result = result.replacingOccurrences(of: latex, with: unicode)
        }

        // 上标 ^{...} 或 ^x
        result = applyScript(pattern: #"\^\{([^{}]+)\}"#, in: result, table: superscriptMap)
        result = applyScript(pattern: #"\^([0-9a-zA-Z\+\-])"#, in: result, table: superscriptMap)

        // 下标 _{...} 或 _x
        result = applyScript(pattern: #"_\{([^{}]+)\}"#, in: result, table: subscriptMap)
        result = applyScript(pattern: #"_([0-9a-zA-Z\+\-])"#, in: result, table: subscriptMap)

        // 清理常见排版命令
        for cmd in ["\\left", "\\right", "\\text", "\\mathrm", "\\mathbf", "\\,", "\\;", "\\!"] {
            result = result.replacingOccurrences(of: cmd, with: "")
        }
        result = result.replacingOccurrences(of: "{", with: "")
        result = result.replacingOccurrences(of: "}", with: "")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func applyScript(pattern: String, in text: String, table: [Character: Character]) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var current = text
        while true {
            let ns = current as NSString
            guard let match = regex.firstMatch(in: current, range: NSRange(location: 0, length: ns.length)) else { break }
            let token = ns.substring(with: match.range(at: 1))
            let mapped = String(token.map { table[$0] ?? $0 })
            current = ns.replacingCharacters(in: match.range, with: mapped)
        }
        return current
    }

    private static func replacePattern(_ pattern: String, in text: String, transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            let inner = ns.substring(with: match.range(at: 1))
            let replacement = transform(inner)
            if let range = Range(match.range, in: result) {
                result.replaceSubrange(range, with: replacement)
            }
        }
        return result
    }
}

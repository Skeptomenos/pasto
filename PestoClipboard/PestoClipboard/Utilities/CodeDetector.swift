import AppKit
import SwiftUI

/// Detects code snippets and produces lightweight syntax-highlighted AttributedStrings for Paste Code cards.
public enum CodeDetector {
    private static let strongPrefixes = [
        "import ", "from ", "package ", "#include", "#!/",
        "func ", "struct ", "class ", "enum ", "protocol ", "extension ", "@main", "@Test",
        "const ", "let ", "var ", "export ", "function ", "interface ", "type ",
        "def ", "async def ", "pub fn ", "fn ", "impl ",
        "SELECT ", "INSERT INTO ", "UPDATE ", "CREATE TABLE ",
        "<!DOCTYPE", "<html", "<div", "<svg"
    ]

    private static let shellPrefixes = [
        "brew ", "git ", "npm ", "pnpm ", "yarn ", "cargo ", "docker ", "kubectl ",
        "curl ", "python3 ", "swift ", "xcodebuild ", "make ", "cd ", "mkdir ", "export "
    ]

    public nonisolated static func looksLikeCode(_ rawText: String?) -> Bool {
        guard let rawText else { return false }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return false }

        // Don't classify single URLs or colors as code
        if !trimmed.contains("\n") && (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")) {
            return false
        }
        if ColorParser.parse(trimmed) != nil {
            return false
        }

        // JSON object / array heuristic
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}") && trimmed.contains(":")) ||
           (trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && trimmed.contains("{")) {
            return true
        }

        // Shell one-liner heuristic
        if !trimmed.contains("\n") {
            for prefix in shellPrefixes where trimmed.hasPrefix(prefix) {
                return true
            }
        }

        let lines = trimmed.components(separatedBy: .newlines)
        for line in lines.prefix(8) {
            let l = line.trimmingCharacters(in: .whitespaces)
            for prefix in strongPrefixes where l.hasPrefix(prefix) {
                return true
            }
        }

        guard lines.count >= 2 else { return false }

        var codeSignals = 0
        if trimmed.contains("{") && trimmed.contains("}") { codeSignals += 2 }
        if trimmed.contains("->") || trimmed.contains("=>") || trimmed.contains(":=") { codeSignals += 2 }
        if trimmed.contains("();") || trimmed.contains("});") { codeSignals += 2 }
        if lines.filter({ $0.hasPrefix("    ") || $0.hasPrefix("\t") || $0.hasPrefix("  ") }).count >= 2 {
            codeSignals += 1
        }
        if lines.filter({ $0.trimmingCharacters(in: .whitespaces).hasSuffix(";") || $0.trimmingCharacters(in: .whitespaces).hasSuffix("{") }).count >= 2 {
            codeSignals += 1
        }

        return codeSignals >= 3
    }

    // MARK: - Lightweight Syntax Highlighting

    private static let keywords: Set<String> = [
        "import", "from", "export", "default", "return", "if", "else", "guard", "switch", "case",
        "for", "in", "while", "break", "continue", "func", "function", "def", "fn", "struct",
        "class", "enum", "protocol", "extension", "interface", "type", "let", "var", "const",
        "static", "public", "private", "internal", "async", "await", "try", "catch", "throw",
        "throws", "true", "false", "nil", "null", "None", "True", "False", "self", "Self",
        "some", "any", "init", "deinit", "where", "as", "is", "new", "SELECT", "FROM", "WHERE"
    ]

    public static func highlightedAttributedString(
        for code: String,
        colorScheme: ColorScheme,
        maxLength: Int = 500,
        fontSize: CGFloat = 11.5
    ) -> AttributedString {
        let snippet = code.count > maxLength ? String(code.prefix(maxLength)) : code
        let baseColor: NSColor = colorScheme == .dark
            ? NSColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 1.0)
            : NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 1.0)
        let keywordColor: NSColor = colorScheme == .dark
            ? NSColor(srgbRed: 0.80, green: 0.47, blue: 0.98, alpha: 1.0)
            : NSColor(srgbRed: 0.61, green: 0.15, blue: 0.69, alpha: 1.0)
        let stringColor: NSColor = colorScheme == .dark
            ? NSColor(srgbRed: 0.98, green: 0.52, blue: 0.45, alpha: 1.0)
            : NSColor(srgbRed: 0.77, green: 0.16, blue: 0.11, alpha: 1.0)
        let commentColor: NSColor = colorScheme == .dark
            ? NSColor(srgbRed: 0.48, green: 0.54, blue: 0.62, alpha: 1.0)
            : NSColor(srgbRed: 0.42, green: 0.48, blue: 0.54, alpha: 1.0)
        let typeColor: NSColor = colorScheme == .dark
            ? NSColor(srgbRed: 0.36, green: 0.78, blue: 0.98, alpha: 1.0)
            : NSColor(srgbRed: 0.04, green: 0.44, blue: 0.72, alpha: 1.0)

        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)

        let nsAttr = NSMutableAttributedString(
            string: snippet,
            attributes: [
                .font: font,
                .foregroundColor: baseColor
            ]
        )

        let nsString = snippet as NSString
        let fullRange = NSRange(location: 0, length: nsString.length)

        // Highlight word tokens (keywords + PascalCase types)
        if let wordRegex = try? NSRegularExpression(pattern: "\\b[A-Za-z_][A-Za-z0-9_]*\\b") {
            for match in wordRegex.matches(in: snippet, range: fullRange) {
                let token = nsString.substring(with: match.range)
                if keywords.contains(token) {
                    nsAttr.addAttributes([.foregroundColor: keywordColor, .font: boldFont], range: match.range)
                } else if let first = token.first, first.isUppercase, token.count > 1 {
                    nsAttr.addAttribute(.foregroundColor, value: typeColor, range: match.range)
                }
            }
        }

        // Highlight string literals
        if let strRegex = try? NSRegularExpression(pattern: "\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'") {
            for match in strRegex.matches(in: snippet, range: fullRange) {
                nsAttr.addAttribute(.foregroundColor, value: stringColor, range: match.range)
            }
        }

        // Highlight line comments
        if let commentRegex = try? NSRegularExpression(pattern: "(?m)(//.*$|#(?!!).*$)") {
            for match in commentRegex.matches(in: snippet, range: fullRange) {
                nsAttr.addAttribute(.foregroundColor, value: commentColor, range: match.range)
            }
        }

        if let swiftAttr = try? AttributedString(nsAttr, including: \.appKit) {
            return swiftAttr
        }
        return AttributedString(snippet)
    }
}

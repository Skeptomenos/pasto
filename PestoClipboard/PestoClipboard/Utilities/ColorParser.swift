import AppKit
import SwiftUI

/// Represents a parsed CSS/Hex/RGB/HSL color value for Paste Color Swatch cards.
public struct ParsedColor: Equatable, Sendable {
    public let hex: String
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public var rgbString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        if alpha < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r, g, b, alpha)
        }
        return "rgb(\(r), \(g), \(b))"
    }

    public var hslString: String {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0

        var h: Double = 0
        var s: Double = 0

        if delta > 0.0001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == red {
                h = ((green - blue) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == green {
                h = ((blue - red) / delta) + 2.0
            } else {
                h = ((red - green) / delta) + 4.0
            }
            h *= 60.0
            if h < 0 { h += 360.0 }
        }

        return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
    }

    /// Relative luminance check so Color cards pick crisp white vs dark text automatically.
    public var prefersLightForeground: Bool {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
        return luminance < 0.48
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

public enum ColorParser {
    /// Parses single-token `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(...)`, `rgba(...)`, or `hsl(...)` strings.
    public nonisolated static func parse(_ rawText: String?) -> ParsedColor? {
        guard let rawText else { return nil }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ";"))
        guard !trimmed.isEmpty, trimmed.count <= 48, !trimmed.contains("\n") else {
            return nil
        }

        if trimmed.hasPrefix("#") {
            return parseHex(trimmed)
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            return parseRGB(lower)
        }
        if lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(") {
            return parseHSL(lower)
        }
        return nil
    }

    nonisolated private static func parseHex(_ text: String) -> ParsedColor? {
        let hexBody = String(text.dropFirst())
        guard hexBody.allSatisfy({ $0.isHexDigit }) else { return nil }

        let r, g, b, a: Double
        switch hexBody.count {
        case 3:
            let chars = Array(hexBody)
            guard let rv = UInt8(String([chars[0], chars[0]]), radix: 16),
                  let gv = UInt8(String([chars[1], chars[1]]), radix: 16),
                  let bv = UInt8(String([chars[2], chars[2]]), radix: 16) else { return nil }
            r = Double(rv) / 255.0
            g = Double(gv) / 255.0
            b = Double(bv) / 255.0
            a = 1.0
        case 4:
            let chars = Array(hexBody)
            guard let rv = UInt8(String([chars[0], chars[0]]), radix: 16),
                  let gv = UInt8(String([chars[1], chars[1]]), radix: 16),
                  let bv = UInt8(String([chars[2], chars[2]]), radix: 16),
                  let av = UInt8(String([chars[3], chars[3]]), radix: 16) else { return nil }
            r = Double(rv) / 255.0
            g = Double(gv) / 255.0
            b = Double(bv) / 255.0
            a = Double(av) / 255.0
        case 6:
            guard let val = UInt32(hexBody, radix: 16) else { return nil }
            r = Double((val >> 16) & 0xFF) / 255.0
            g = Double((val >> 8) & 0xFF) / 255.0
            b = Double(val & 0xFF) / 255.0
            a = 1.0
        case 8:
            guard let val = UInt64(hexBody, radix: 16) else { return nil }
            r = Double((val >> 24) & 0xFF) / 255.0
            g = Double((val >> 16) & 0xFF) / 255.0
            b = Double((val >> 8) & 0xFF) / 255.0
            a = Double(val & 0xFF) / 255.0
        default:
            return nil
        }

        return makeParsedColor(r: r, g: g, b: b, a: a)
    }

    nonisolated private static func parseRGB(_ text: String) -> ParsedColor? {
        guard let openIdx = text.firstIndex(of: "("),
              let closeIdx = text.lastIndex(of: ")"),
              closeIdx == text.index(before: text.endIndex) else { return nil }

        let inner = text[text.index(after: openIdx)..<closeIdx]
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard parts.count == 3 || parts.count == 4 else { return nil }

        func parseChannel(_ s: String) -> Double? {
            if s.hasSuffix("%"), let pct = Double(s.dropLast()) {
                return (pct / 100.0).clamped(to: 0...1)
            }
            guard let v = Double(s), v >= 0, v <= 255 else { return nil }
            return v / 255.0
        }

        guard let r = parseChannel(parts[0]),
              let g = parseChannel(parts[1]),
              let b = parseChannel(parts[2]) else { return nil }

        var a = 1.0
        if parts.count == 4 {
            let alphaStr = parts[3]
            if alphaStr.hasSuffix("%"), let pct = Double(alphaStr.dropLast()) {
                a = (pct / 100.0).clamped(to: 0...1)
            } else if let av = Double(alphaStr), av >= 0, av <= 1 {
                a = av
            } else {
                return nil
            }
        }

        return makeParsedColor(r: r, g: g, b: b, a: a)
    }

    nonisolated private static func parseHSL(_ text: String) -> ParsedColor? {
        guard let openIdx = text.firstIndex(of: "("),
              let closeIdx = text.lastIndex(of: ")"),
              closeIdx == text.index(before: text.endIndex) else { return nil }

        let inner = text[text.index(after: openIdx)..<closeIdx]
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard parts.count == 3 || parts.count == 4 else { return nil }
        let hStr = parts[0].replacingOccurrences(of: "deg", with: "")
        guard let hRaw = Double(hStr),
              parts[1].hasSuffix("%"), let sPct = Double(parts[1].dropLast()),
              parts[2].hasSuffix("%"), let lPct = Double(parts[2].dropLast()),
              (0...100).contains(sPct), (0...100).contains(lPct) else { return nil }

        var a = 1.0
        if parts.count == 4 {
            if parts[3].hasSuffix("%"), let pct = Double(parts[3].dropLast()) {
                a = (pct / 100.0).clamped(to: 0...1)
            } else if let av = Double(parts[3]), (0...1).contains(av) {
                a = av
            } else {
                return nil
            }
        }

        let h = ((hRaw.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        let s = sPct / 100.0
        let l = lPct / 100.0

        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs(((h / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = l - c / 2.0

        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }

        return makeParsedColor(r: r1 + m, g: g1 + m, b: b1 + m, a: a)
    }

    nonisolated private static func makeParsedColor(r: Double, g: Double, b: Double, a: Double) -> ParsedColor {
        let ri = Int((r.clamped(to: 0...1) * 255).rounded())
        let gi = Int((g.clamped(to: 0...1) * 255).rounded())
        let bi = Int((b.clamped(to: 0...1) * 255).rounded())
        let hex = String(format: "#%02X%02X%02X", ri, gi, bi)
        return ParsedColor(
            hex: hex,
            red: r.clamped(to: 0...1),
            green: g.clamped(to: 0...1),
            blue: b.clamped(to: 0...1),
            alpha: a.clamped(to: 0...1)
        )
    }
}

// MARK: - Color / NSColor Hex Extensions

public extension Color {
    init?(hex: String) {
        guard let parsed = ColorParser.parse(hex.hasPrefix("#") ? hex : "#\(hex)") else {
            return nil
        }
        self = parsed.swiftUIColor
    }
}

public extension NSColor {
    convenience init?(hex: String) {
        guard let parsed = ColorParser.parse(hex.hasPrefix("#") ? hex : "#\(hex)") else {
            return nil
        }
        self.init(srgbRed: parsed.red, green: parsed.green, blue: parsed.blue, alpha: parsed.alpha)
    }

    var hexString: String? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        let r = Int((rgb.redComponent.clamped(to: 0...1) * 255).rounded())
        let g = Int((rgb.greenComponent.clamped(to: 0...1) * 255).rounded())
        let b = Int((rgb.blueComponent.clamped(to: 0...1) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

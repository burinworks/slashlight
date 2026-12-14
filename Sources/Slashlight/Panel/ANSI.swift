import SwiftUI

enum ANSI {
    enum Colour: Equatable {
        case palette(Int)
        case rgb(Int, Int, Int)
    }

    struct Style: Equatable {
        var foreground: Colour?
        var background: Colour?
        var bold = false
        var dim = false
        var italic = false
        var underline = false
    }

    struct Run: Equatable {
        var text: String
        var style: Style
    }

    private static let sequence = try! Regex(#"\x1B\[([0-9;?]*)([A-Za-z])"#)

    static func strip(_ s: String) -> String { runs(s).map(\.text).joined() }

    static func runs(_ s: String) -> [Run] {
        guard s.contains("\u{1B}") else { return [Run(text: s, style: Style())] }
        var out: [Run] = []
        var style = Style()
        var rest = s[...]
        func append(_ text: Substring) {
            guard !text.isEmpty else { return }
            if let last = out.last, last.style == style { out[out.count - 1].text += text } else { out.append(Run(text: String(text), style: style)) }
        }
        while let match = rest.firstMatch(of: sequence) {
            append(rest[..<match.range.lowerBound])
            if match.output[2].substring == "m" { apply(String(match.output[1].substring ?? ""), to: &style) }
            rest = rest[match.range.upperBound...]
        }
        append(rest)
        return out
    }

    private static func apply(_ params: String, to style: inout Style) {
        var codes = params.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        if codes.isEmpty { codes = [0] }
        var i = 0
        while i < codes.count {
            let c = codes[i]
            switch c {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 30...37: style.foreground = .palette(c - 30)
            case 90...97: style.foreground = .palette(c - 90 + 8)
            case 39: style.foreground = nil
            case 40...47: style.background = .palette(c - 40)
            case 100...107: style.background = .palette(c - 100 + 8)
            case 49: style.background = nil
            case 38, 48:
                var colour: Colour?
                if i + 2 < codes.count, codes[i + 1] == 5 {
                    colour = .palette(codes[i + 2]); i += 2
                } else if i + 4 < codes.count, codes[i + 1] == 2 {
                    colour = .rgb(codes[i + 2], codes[i + 3], codes[i + 4]); i += 4
                }
                if c == 38 { style.foreground = colour } else { style.background = colour }
            default: break
            }
            i += 1
        }
    }

    static func attributed(_ s: String) -> AttributedString {
        var out = AttributedString()
        for run in runs(s) {
            var part = AttributedString(run.text)
            if let f = run.style.foreground { part.foregroundColor = color(f).opacity(run.style.dim ? 0.6 : 1) }
            else if run.style.dim { part.foregroundColor = Theme.text.opacity(0.6) }
            if let b = run.style.background { part.backgroundColor = color(b) }
            if run.style.underline { part.underlineStyle = .single }
            if run.style.bold || run.style.italic {
                var intents: InlinePresentationIntent = []
                if run.style.bold { intents.insert(.stronglyEmphasized) }
                if run.style.italic { intents.insert(.emphasized) }
                part.inlinePresentationIntent = intents
            }
            out += part
        }
        return out
    }

    private static let base: [(Double, Double, Double)] = [
        (0, 0, 0), (0.80, 0.19, 0.19), (0.20, 0.66, 0.33), (0.78, 0.62, 0.10),
        (0.23, 0.45, 0.86), (0.70, 0.35, 0.80), (0.15, 0.65, 0.70), (0.80, 0.80, 0.80),
        (0.45, 0.45, 0.45), (0.95, 0.35, 0.35), (0.35, 0.85, 0.45), (0.95, 0.80, 0.30),
        (0.45, 0.62, 1.00), (0.85, 0.50, 0.95), (0.35, 0.85, 0.90), (1, 1, 1),
    ]

    private static func color(_ c: Colour) -> Color {
        switch c {
        case .rgb(let r, let g, let b):
            return Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
        case .palette(let n) where (0..<16).contains(n):
            let (r, g, b) = base[n]
            return Color(red: r, green: g, blue: b)
        case .palette(let n) where (16..<232).contains(n):
            let v = n - 16
            let step = { (x: Int) in x == 0 ? 0.0 : (Double(x) * 40 + 55) / 255 }
            return Color(red: step(v / 36), green: step(v / 6 % 6), blue: step(v % 6))
        case .palette(let n):
            let level = (Double(max(0, min(n, 255) - 232)) * 10 + 8) / 255
            return Color(white: level)
        }
    }
}

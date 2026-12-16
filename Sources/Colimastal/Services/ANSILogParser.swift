import AppKit
import Foundation

/// Parses ANSI SGR escape sequences (`\u{1B}[...m`) into attributed text segments
/// and strips unsupported CSI control sequences.
enum ANSILogParser {
    struct Style: Sendable, Equatable {
        var foregroundColor: NSColor?
        var isBold: Bool = false

        static let `default` = Style()
    }

    struct Segment: Sendable, Equatable {
        let text: String
        let style: Style
    }

    static func parse(_ input: String) -> [Segment] {
        // Fast path when no ESC character is present.
        guard input.contains("\u{1B}") else {
            return input.isEmpty ? [] : [Segment(text: input, style: .default)]
        }

        var segments: [Segment] = []
        var currentStyle = Style.default
        var currentText = ""

        var idx = input.startIndex
        while idx < input.endIndex {
            if input[idx] == "\u{1B}" {
                let nextIdx = input.index(after: idx)
                if nextIdx < input.endIndex, input[nextIdx] == "[" {
                    // Flush accumulated text before handling CSI sequence.
                    if !currentText.isEmpty {
                        segments.append(Segment(text: currentText, style: currentStyle))
                        currentText.removeAll(keepingCapacity: true)
                    }

                    // Scan until CSI final byte in 0x40...0x7E ('@'...'~')
                    var scan = input.index(after: nextIdx)
                    var params = ""
                    var finalChar: Character?

                    while scan < input.endIndex {
                        let ch = input[scan]
                        if let ascii = ch.asciiValue, (0x40...0x7E).contains(ascii) {
                            finalChar = ch
                            scan = input.index(after: scan)
                            break
                        }
                        params.append(ch)
                        scan = input.index(after: scan)
                    }

                    if finalChar == "m" {
                        applySGR(params: params, to: &currentStyle)
                    }
                    idx = scan
                    continue
                }
            }

            currentText.append(input[idx])
            idx = input.index(after: idx)
        }

        if !currentText.isEmpty {
            segments.append(Segment(text: currentText, style: currentStyle))
        }

        return segments
    }

    static func attributedString(
        for input: String,
        defaultColor: NSColor,
        font: NSFont,
        boldFont: NSFont? = nil,
        defaultAttributes: [NSAttributedString.Key: Any]? = nil
    ) -> NSAttributedString {
        let baseAttrs = defaultAttributes ?? [
            .font: font,
            .foregroundColor: defaultColor
        ]
        // Fast path when no ESC character is present.
        guard input.contains("\u{1B}") else {
            return NSAttributedString(string: input, attributes: baseAttrs)
        }

        let segments = parse(input)
        let result = NSMutableAttributedString()
        let resolvedBoldFont = boldFont ?? NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold)

        for segment in segments {
            if segment.style.foregroundColor == nil && !segment.style.isBold {
                result.append(NSAttributedString(string: segment.text, attributes: baseAttrs))
            } else {
                let color = segment.style.foregroundColor ?? defaultColor
                let segFont = segment.style.isBold ? resolvedBoldFont : font
                result.append(NSAttributedString(
                    string: segment.text,
                    attributes: [
                        .font: segFont,
                        .foregroundColor: color
                    ]
                ))
            }
        }
        return result
    }

    private static func applySGR(params: String, to style: inout Style) {
        if params.isEmpty {
            style = .default
            return
        }

        let codes = params.split(separator: ";").compactMap { Int($0) }
        if codes.isEmpty {
            style = .default
            return
        }

        for code in codes {
            switch code {
            case 0:
                style = .default
            case 1:
                style.isBold = true
            case 22:
                style.isBold = false
            case 39:
                style.foregroundColor = nil
            case 30: style.foregroundColor = .secondaryLabelColor
            case 31: style.foregroundColor = .systemRed
            case 32: style.foregroundColor = .systemGreen
            case 33: style.foregroundColor = .systemYellow
            case 34: style.foregroundColor = .systemBlue
            case 35: style.foregroundColor = .systemPurple
            case 36: style.foregroundColor = .systemTeal
            case 37: style.foregroundColor = .labelColor
            case 90: style.foregroundColor = .tertiaryLabelColor
            case 91: style.foregroundColor = .systemRed
            case 92: style.foregroundColor = .systemGreen
            case 93: style.foregroundColor = .systemYellow
            case 94: style.foregroundColor = .systemBlue
            case 95: style.foregroundColor = .systemPink
            case 96: style.foregroundColor = .systemCyan
            case 97: style.foregroundColor = .labelColor
            default:
                break
            }
        }
    }
}

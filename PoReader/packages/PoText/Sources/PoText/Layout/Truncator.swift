import UIKit

/// Only the final line is rebuilt. All offsets in this line are local until
/// materialization; the source string is never edited.
struct Truncator {
    let typesetter: any LineTypesetter
    let input: TypesettingInput
    let source: NSAttributedString
    let start: Int
    let visibleEnd: Int
    let width: CGFloat
    let displayStart: Int

    struct Result {
        let line: any ShapedLine
        let string: NSString
        let segments: [PoText.IndexMap.Segment]
    }

    func truncate(_ mode: PoText.Container.Truncation, token: NSAttributedString) -> Result {
        let text = input.string
        let tokenString = token.string as NSString
        let marker = NSMutableAttributedString(attributedString: token)
        marker.addAttribute(.init("PoText.Token"), value: true, range: NSRange(location: 0, length: token.length))
        // A bounded input contains only the leading runs. Grow a separate tail
        // as candidates are tested, keeping all offsets relative to the original.
        var tail: NSAttributedString?
        func substring(_ range: Range<Int>) -> NSAttributedString {
            if range.upperBound <= source.length {
                return source.attributedSubstring(from: NSRange(range))
            }
            if let tail, tail.length >= range.count {
                return tail.attributedSubstring(from: NSRange(location: tail.length - range.count, length: range.count))
            }
            let value = input.attributedString(in: range)
            tail = value
            return value
        }
        func measure(_ value: NSAttributedString) -> CGFloat {
            typesetter.measureWidth(value)
        }
        // Boundary arrays are in increasing number of retained graphemes.
        func fit(_ choices: [Int], from knownFit: Int = 0, _ fits: (Int) -> Bool) -> Int {
            var low = knownFit, high = choices.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if fits(choices[mid]) { low = mid } else { high = mid - 1 }
            }
            return choices[low]
        }
        var prefix = start
        var suffix = text.length
        var tokenEnd = token.length
        let tokenWidth = measure(marker)
        if tokenWidth > width {
            var ends = [0]
            while let i = ends.last, i < token.length {
                ends.append(tokenString.rangeOfComposedCharacterSequence(at: i).upperBound)
            }
            tokenEnd = fit(ends) { measure(marker.attributedSubstring(from: NSRange(location: 0, length: $0))) <= width }
            marker.deleteCharacters(in: NSRange(tokenEnd..<token.length))
        }

        func candidate(_ left: Int, _ right: Int) -> NSAttributedString {
            let value = NSMutableAttributedString(attributedString: substring(start..<left))
            value.append(marker)
            if right < text.length { value.append(substring(right..<text.length)) }
            return value
        }

        if tokenEnd == token.length {
            let prefixBudget: CGFloat
            switch mode {
            case .tail: prefixBudget = width
            case .middle: prefixBudget = (width + tokenWidth) / 2
            default: prefixBudget = 0
            }
            if prefixBudget > 0 {
                var ends = [start]
                while let i = ends.last, i < visibleEnd {
                    let next = text.rangeOfComposedCharacterSequence(at: i).upperBound
                    guard next <= visibleEnd, !text.substring(with: NSRange(i..<next)).contains(where: \.isNewline) else { break }
                    ends.append(next)
                }
                prefix = fit(ends) { measure(candidate($0, text.length)) <= prefixBudget }
            }
            if case .tail = mode {
                // No suffix.
            } else {
                // Grow exponentially to avoid shaping the entire hidden text in
                // every step of a binary search on a long paragraph.
                var starts = [text.length]
                var knownFit = 0
                while let i = starts.last, i > prefix {
                    let next = text.rangeOfComposedCharacterSequence(at: i - 1).location
                    guard next > prefix, !text.substring(with: NSRange(next..<i)).contains(where: \.isNewline) else { break }
                    starts.append(next)
                    let n = starts.count - 1
                    if n.nonzeroBitCount == 1 {
                        if measure(candidate(prefix, next)) > width {
                            starts.removeLast()
                            break
                        }
                        knownFit = n
                    }
                }
                suffix = fit(starts, from: knownFit) { measure(candidate(prefix, $0)) <= width }
            }
        }
        let final = candidate(prefix, suffix)
        var segments: [PoText.IndexMap.Segment] = []
        var cursor = displayStart
        func append(_ length: Int, _ origin: PoText.Position.Origin, _ offset: Int) {
            guard length > 0 else { return }
            segments.append(.init(display: cursor..<(cursor + length), start: .init(origin: origin, offset: offset)))
            cursor += length
        }
        append(prefix - start, .source, start)
        append(tokenEnd, .token, 0)
        append(text.length - suffix, .source, suffix)
        return Result(line: typesetter.unwrappedLine(final),
                      string: final.string as NSString, segments: segments)
    }
}

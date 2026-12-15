import CoreText
import UIKit

struct CoreTextTypesetter: LineTypesetter {
    private let typesetter: CTTypesetter
    private let string: NSString

    static func prefixLength(for source: TypesettingInput, in container: PoText.Container) -> Int? {
        // For uniform multi-line text CTTypesetter already breaks on demand.
        // With many runs, avoiding hidden attribute conversion pays off.
        guard container.lineLimit == 1 || source.text.runs.count >= 128 else { return nil }
        return source.layoutPrefixLength(in: container)
    }

    init(source: NSAttributedString, lineLimit: Int?) {
        typesetter = CTTypesetterCreateWithAttributedString(source)
        string = source.string as NSString
    }

    static func addAttachment(_ metrics: AttachmentMetrics, to attributes: inout [NSAttributedString.Key: Any]) {
        attributes[.init(kCTRunDelegateAttributeName as String)] = metrics.delegate()
    }

    func line(at start: Int, width: CGFloat, byCharacter: Bool) -> any ShapedLine {
        let count = byCharacter ? CTTypesetterSuggestClusterBreak(typesetter, start, width)
                                : CTTypesetterSuggestLineBreak(typesetter, start, width)
        var length = count
        if byCharacter, count > 0, start + count < string.length {
            // A shaping cluster may end inside a composed character.
            length = string.rangeOfComposedCharacterSequence(at: start + count).location - start
        }
        if length <= 0 { length = string.rangeOfComposedCharacterSequence(at: start).length }
        // NSString reports CR and LF separately. A Windows newline is one break.
        if start + length < string.length, string.character(at: start + length - 1) == 13,
           string.character(at: start + length) == 10 { length += 1 }
        return CoreTextLine(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length)))
    }

    func unwrappedLine(_ value: NSAttributedString) -> any ShapedLine {
        CoreTextLine(CTLineCreateWithAttributedString(value))
    }

    func measureWidth(_ value: NSAttributedString) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(value), nil, nil, nil))
    }
}

private extension AttachmentMetrics {
    func delegate() -> CTRunDelegate {
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateCurrentVersion,
            dealloc: { Unmanaged<AttachmentMetrics>.fromOpaque($0).release() },
            getAscent: { Unmanaged<AttachmentMetrics>.fromOpaque($0).takeUnretainedValue().ascent },
            getDescent: { Unmanaged<AttachmentMetrics>.fromOpaque($0).takeUnretainedValue().descent },
            getWidth: { Unmanaged<AttachmentMetrics>.fromOpaque($0).takeUnretainedValue().width })
        return CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(self).toOpaque())!
    }
}

private struct CoreTextLine: ShapedLine {
    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
    let length: Int
    let base: Int

    init(_ line: CTLine) {
        self.line = line
        var a: CGFloat = 0, d: CGFloat = 0
        let total = CTLineGetTypographicBounds(line, &a, &d, nil)
        width = max(0, total - CTLineGetTrailingWhitespaceWidth(line))
        ascent = a
        descent = d
        let range = CTLineGetStringRange(line)
        length = range.length
        base = range.location
    }

    func justified(to width: CGFloat) -> any ShapedLine {
        guard let adjusted = CTLineCreateJustifiedLine(line, 1, width) else { return self }
        return CoreTextLine(adjusted)
    }

    func offset(alignment: NSTextAlignment, available: CGFloat) -> CGFloat {
        let extra = max(0, available - width)
        switch alignment {
        case .center: return extra / 2
        case .right: return extra
        case .natural:
            let runs = CTLineGetGlyphRuns(line) as! [CTRun]
            let first = runs.min { CTRunGetStringRange($0).location < CTRunGetStringRange($1).location }
            return first.map { CTRunGetStatus($0).contains(.rightToLeft) } == true ? extra : 0
        default: return 0
        }
    }

    /// Copy glyphs instead of publishing CTLine/CTRun across isolation boundaries.
    func fragments(rect: CGRect, baseline: CGFloat, start: Int, string: NSString) -> [GlyphFragment] {
        let delta = start - base
        return (CTLineGetGlyphRuns(line) as! [CTRun]).compactMap { run in
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { return nil }
            let all = CFRange(location: 0, length: 0)
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let font = attrs[kCTFontAttributeName] as! UIFont
            let range = CTRunGetStringRange(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &glyphs)
            CTRunGetPositions(run, all, &positions)
            // Only glyphs and positions escape. Borrow the run's other buffers
            // while building clusters and copy only if Core Text cannot lend them.
            defer { withExtendedLifetime(run) {} }
            let advances = CTRunGetAdvancesPtr(run)
            let indices = CTRunGetStringIndicesPtr(run)
            var copiedAdvances = [CGSize]()
            var copiedIndices = [CFIndex]()
            if advances == nil {
                copiedAdvances = Array(repeating: .zero, count: count)
                CTRunGetAdvances(run, all, &copiedAdvances)
            }
            if indices == nil {
                copiedIndices = Array(repeating: 0, count: count)
                CTRunGetStringIndices(run, all, &copiedIndices)
            }
            func sourceIndex(_ i: Int) -> Int { indices?[i] ?? copiedIndices[i] }
            var bounds = CGRect.null
            var clusters: [GlyphFragment.Cluster] = []
            clusters.reserveCapacity(count)
            let isAttachment = attrs[kCTRunDelegateAttributeName] != nil
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTRunGetTypographicBounds(run, all, &ascent, &descent, nil)
            let y = isAttachment ? baseline - ascent : rect.minY
            let h = isAttachment ? ascent + descent : rect.height
            let end = range.location + range.length
            let rtl = CTRunGetStatus(run).contains(.rightToLeft)
            for i in 0..<count {
                let box = CGRect(x: rect.minX + positions[i].x, y: y,
                                 width: (advances?[i] ?? copiedAdvances[i]).width, height: h)
                bounds = bounds.union(box)
                let index = sourceIndex(i)
                guard index >= 0, index < string.length else { continue }
                // Interior printable ASCII with ASCII neighbours is always a
                // standalone grapheme. Keep ligatures via the next glyph index.
                let composed: NSRange
                if (32...126).contains(string.character(at: index)),
                   index == 0 || string.character(at: index - 1) < 128,
                   index + 1 == string.length || string.character(at: index + 1) < 128 {
                    composed = NSRange(location: index, length: 1)
                } else {
                    composed = string.rangeOfComposedCharacterSequence(at: index)
                }
                let next = rtl ? i - 1 : i + 1
                let upper = max(composed.upperBound, (0..<count).contains(next) ? sourceIndex(next) : end)
                let logical = (composed.location + delta)..<(upper + delta)
                if let last = clusters.last, last.range.lowerBound == logical.lowerBound {
                    clusters[clusters.count - 1] = .init(range: logical.lowerBound..<max(logical.upperBound, last.range.upperBound),
                                                        rect: last.rect.union(box))
                } else {
                    clusters.append(.init(range: logical, rect: box))
                }
            }
            let batch = GlyphBatch(font: font, glyphs: glyphs, positions: positions)
            return GlyphFragment(font: font, batches: [batch],
                                 range: (range.location + delta)..<(end + delta), rect: bounds, clusters: clusters)
        }
    }
}

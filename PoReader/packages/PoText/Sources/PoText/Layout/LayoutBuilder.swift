import UIKit

/// One synchronous request. Native lines never escape the builder.
struct LayoutBuilder {
    let engine: TextLayoutEngine
    let container: TextContainer
    let cancellable: Bool

    private var backend: any LineTypesetter.Type { engine.backend }
    private var width: CGFloat { min(container.width, 1_000_000) - container.insets.left - container.insets.right }
    private var limit: CGFloat { container.height - container.insets.bottom }

    private struct Row {
        let start: Int
        var slot: CGRect
        let style: PoText.ParagraphStyle
        var shape: any ShapedLine

        var height: CGFloat { shape.height(for: style) }
        var bottom: CGFloat { slot.minY + height }
    }

    func make(_ text: PoText, environment: TextEnvironment, measuring: Bool) -> TextLayout {
        let inset = container.insets
        let source = text.typesettingString(environment, using: backend)
        let string = source.string as NSString
        let prefix = backend.prefixLength(for: source, in: container)
        var rows: [Row]
        let cursor: Int, typesetter: any LineTypesetter
        (rows, cursor, typesetter) = placeRows(text, source: source, prefixLength: prefix)
        let truncated = cursor < text.length
        var replacement: Truncator.Result?
        var token = PoText()
        if truncated, case .clip = container.truncation {
            // Preserve the last visible line verbatim.
        } else if truncated && !(cancellable && Task.isCancelled) {
            while var last = rows.popLast() {
                if cancellable && Task.isCancelled { break }
                let base = text.runs[text.runIndex(at: last.start)].style
                token = PoText(style: .init(font: base.typography.font, color: base.paint.foreground)) {
                    container.truncation.token
                }
                let start = last.start
                let end = start + last.shape.length
                let marker = token.typesettingString(environment, using: backend)
                func truncate(_ width: CGFloat) -> Truncator.Result {
                    Truncator(typesetter: typesetter, source: source, start: start, visibleEnd: end,
                              width: width, displayStart: start).truncate(container.truncation, token: marker)
                }
                var result = truncate(last.slot.width)
                last.shape = result.line
                guard fit(&last, reshape: { width in
                    result = truncate(width)
                    return result.line
                }), last.bottom <= limit + 0.001 else { continue }
                if last.shape.length > 0 { rows.append(last); replacement = result }
                break
            }
        }

        var lines = [TextLine]()
        var segments = [TextIndexMap.Segment]()
        let usedWidth = rows.reduce(CGFloat.zero) { max($0, $1.slot.minX + $1.shape.width) }
        var sourceEnd = 0
        for (index, row) in rows.enumerated() {
            if measuring || (cancellable && Task.isCancelled) { break }
            let shape = row.shape
            let isReplacement = replacement != nil && index == rows.count - 1
            if !isReplacement { sourceEnd = row.start + shape.length }
            // The finite shaping limit is not an alignment guide for unconstrained text.
            let available = container.width.isInfinite ? min(row.slot.width, usedWidth - row.slot.minX) : row.slot.width
            let x = row.slot.minX + shape.offset(alignment: row.style.alignment ?? .natural, available: available)
            let rect = CGRect(x: x, y: row.slot.minY, width: shape.width, height: row.height)
            let baseline = rect.midY + (shape.ascent - shape.descent) / 2
            let fragments = shape.fragments(rect: rect, baseline: baseline, start: row.start,
                                            string: isReplacement ? replacement!.string : string)
            lines.append(.init(rect: rect, baseline: baseline, displayRange: row.start..<(row.start + shape.length),
                               fragments: fragments))
        }
        if sourceEnd > 0 {
            segments.append(.init(display: 0..<sourceEnd, start: .init(origin: .source, offset: 0)))
        }
        if let replacement { segments += replacement.segments }
        func ceilPixel(_ value: CGFloat) -> CGFloat { ceil(value * environment.scale) / environment.scale }
        let size = rows.isEmpty ? .zero : CGSize(width: ceilPixel(usedWidth + inset.right),
                                                 height: ceilPixel((rows.last?.bottom ?? 0) + inset.bottom))
        return TextLayout(engine: engine, text: text, container: container, environment: environment, size: size,
                          lines: lines, indexMap: .init(segments: segments), isTruncated: truncated, token: token)
    }

    private func placeRows(_ text: PoText, source: NSAttributedString, prefixLength: Int?) ->
        (rows: [Row], cursor: Int, typesetter: any LineTypesetter) {
        let input = prefixLength.map { source.attributedSubstring(from: NSRange(location: 0, length: $0)) } ?? source
        let typesetter = backend.init(source: input, lineLimit: container.lineLimit)
        let string = source.string as NSString
        let inset = container.insets
        var rows = [Row]()
        var y = inset.top
        var cursor = 0
        var paragraph = PoText.ParagraphStyle()
        var newParagraph = true
        let maxLines = max(0, container.lineLimit ?? Int.max)

        while width > 0, width.isFinite, cursor < input.length, rows.count < maxLines, y < limit {
            if cancellable && Task.isCancelled { break }
            if newParagraph { paragraph = text.runs[text.runIndex(at: cursor)].style.paragraph }
            // Probe the first point of the band before shaping. A continuous exclusion
            // then uses one TextKit page, even for hundreds of consecutive lines.
            guard let slot = availableSlot(at: y, height: 1) else { break }
            func shape(_ width: CGFloat) -> any ShapedLine {
                typesetter.line(at: cursor, width: width, byCharacter: paragraph.wrapsByCharacter == true)
            }
            var row = Row(start: cursor, slot: slot, style: paragraph, shape: shape(slot.width))
            guard fit(&row, reshape: shape) else { break }
            // Never publish the artificial last line, even if its height
            // would cause overflow. Retry from the beginning with full context.
            if let prefixLength, row.shape.length == 0 || cursor + 2 * row.shape.length >= prefixLength {
                return placeRows(text, source: source, prefixLength: nil)
            }
            guard row.shape.length > 0, row.bottom <= limit + 0.001 else { break }
            rows.append(row)
            // A typesetter can force a single oversize cluster into a narrow slot.
            // Keep it as a truncation candidate, never publish an off-screen control.
            if row.shape.width > row.slot.width + 0.001 {
                if case .clip = container.truncation { rows.removeLast() }
                break
            }
            cursor += row.shape.length
            newParagraph = (CharacterSet.newlines as NSCharacterSet).characterIsMember(string.character(at: cursor - 1))
            if paragraph.alignment == .justified, !newParagraph, cursor < text.length, container.width.isFinite {
                rows[rows.count - 1].shape = row.shape.justified(to: row.slot.width)
            }
            y = row.bottom + paragraph.spacing(afterParagraph: newParagraph)
        }
        return (rows, cursor, typesetter)
    }

    /// A change of width can expose taller glyphs. Only grow the checked band
    /// so alternating line heights cannot cause a cycle. Tokens use the same rule.
    private func fit(_ row: inout Row, reshape: (CGFloat) -> any ShapedLine) -> Bool {
        guard !container.exclusions.isEmpty else { return true }
        var checked: CGFloat = 0
        while row.height > checked {
            checked = row.height
            guard let slot = availableSlot(at: row.slot.minY, height: checked) else { return false }
            if slot.width != row.slot.width { row.shape = reshape(slot.width) }
            row.slot = slot
        }
        return true
    }

    private func availableSlot(at top: CGFloat, height: CGFloat) -> CGRect? {
        var band = CGRect(x: container.insets.left, y: top, width: width, height: height)
        if container.exclusions.isEmpty { return band }
        while band.minY < limit {
            let blocked = container.exclusions.filter {
                $0.maxY > band.minY && $0.minY < band.maxY && $0.maxX > band.minX && $0.minX < band.maxX && !$0.isEmpty
            }
            if blocked.isEmpty { return band }
            var cursor = band.minX
            var best: CGRect?
            func considerGap(to end: CGFloat) {
                if end - cursor > (best?.width ?? 0) {
                    best = CGRect(x: cursor, y: band.minY, width: end - cursor, height: height)
                }
            }
            for rect in blocked.sorted(by: { $0.minX < $1.minX }) {
                considerGap(to: rect.minX)
                cursor = max(cursor, rect.maxX)
            }
            considerGap(to: band.maxX)
            if let best { return best }
            guard let next = blocked.map(\.maxY).min(), next.isFinite else { break }
            band.origin.y = next
        }
        return nil
    }
}

import UIKit

/// One synchronous request. Native lines never escape the builder.
struct LayoutBuilder {
    let engine: PoText.LayoutEngine
    let container: PoText.Container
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

    func make(_ text: PoText, environment: PoText.Environment, measuring: Bool,
              defaults: PoText.Style? = nil) -> PoText.Layout {
        let input = TypesettingInput(text, environment: environment, backend: backend, defaults: defaults)
        let prefix = backend.prefixLength(for: input, in: container)
        return make(input, prefix: prefix, measuring: measuring)
    }

    private func make(_ input: TypesettingInput, prefix: Int?, measuring: Bool) -> PoText.Layout {
        let inset = container.insets
        let text = input.text
        let environment = input.environment
        let source = input.attributedString(in: prefix.map { 0..<$0 })
        let string = source.string as NSString
        let typesetter = backend.init(source: source, lineLimit: container.lineLimit)
        guard case (var rows, let cursor)? = placeRows(input, typesetter: typesetter, length: source.length) else {
            // A guessed prefix was too short. Never expose its artificial last line.
            return make(input, prefix: nil, measuring: measuring)
        }
        let truncated = cursor < text.utf16Count
        var replacement: Truncator.Result?
        var token = PoText()
        if truncated, case .clip = container.truncation {
            // Preserve the last visible line verbatim.
        } else if truncated && !(cancellable && Task.isCancelled) {
            while var last = rows.popLast() {
                if cancellable && Task.isCancelled { break }
                token = container.truncation.token.firstLineToken(inheriting: input.style(at: last.start))
                let start = last.start
                let end = start + last.shape.length
                let marker = token.typesettingString(environment, using: backend)
                func truncate(_ width: CGFloat) -> Truncator.Result {
                    Truncator(typesetter: typesetter, input: input, source: source, start: start, visibleEnd: end,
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

        var lines = [PoText.Line]()
        var segments = [PoText.IndexMap.Segment]()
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
        return PoText.Layout(engine: engine, text: text, container: container, environment: environment, size: size,
                          lines: lines, indexMap: .init(segments: segments), isTruncated: truncated, token: token)
    }

    private func placeRows(_ input: TypesettingInput, typesetter: any LineTypesetter, length: Int) ->
        (rows: [Row], cursor: Int)? {
        let inset = container.insets
        var rows = [Row]()
        var y = inset.top
        var cursor = LineCursor(input)
        let maxLines = max(0, container.lineLimit ?? Int.max)

        while width > 0, width.isFinite, cursor.offset < length, rows.count < maxLines, y < limit {
            if cancellable && Task.isCancelled { break }
            // Probe the first point of the band before shaping. A continuous exclusion
            // then uses one TextKit page, even for hundreds of consecutive lines.
            guard let slot = availableSlot(at: y, height: 1) else { break }
            func shape(_ width: CGFloat) -> any ShapedLine {
                cursor.line(using: typesetter, width: width)
            }
            var row = Row(start: cursor.offset, slot: slot, style: cursor.paragraph, shape: shape(slot.width))
            guard fit(&row, reshape: shape) else { break }
            if cursor.needsFullInput(row.shape, length: length) { return nil }
            guard row.shape.length > 0, row.bottom <= limit + 0.001 else { break }
            rows.append(row)
            // A typesetter can force a single oversize cluster into a narrow slot.
            // Keep it as a truncation candidate, never publish an off-screen control.
            if row.shape.exceeds(width: row.slot.width) {
                if case .clip = container.truncation { rows.removeLast() }
                break
            }
            cursor.advance(row.shape)
            if cursor.shouldJustify, container.width.isFinite {
                rows[rows.count - 1].shape = row.shape.justified(to: row.slot.width)
            }
            y = row.bottom + cursor.spacing
        }
        return (rows, cursor.offset)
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

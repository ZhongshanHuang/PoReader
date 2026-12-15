import UIKit

/// Local to one synchronous call. Never store a TextKit object in a PoText.Layout.
final class TextKit1Typesetter: LineTypesetter {
    private let source: NSAttributedString
    private let lineLimit: Int?
    private var page: TextKitPage?

    init(source: NSAttributedString, lineLimit: Int?) {
        self.source = source
        self.lineLimit = lineLimit
    }

    static func addAttachment(_ metrics: AttachmentMetrics, to attributes: inout [NSAttributedString.Key: Any]) {
        let attachment = NSTextAttachment()
        attachment.bounds = CGRect(x: 0, y: -metrics.descent, width: metrics.width,
                                   height: metrics.ascent + metrics.descent)
        attributes[.attachment] = attachment
    }

    func line(at start: Int, width: CGFloat, byCharacter: Bool) -> any ShapedLine {
        // Reuse the native paragraph layout until an exclusion changes the line width.
        if let page, page.container.size.width == width, start >= page.start {
            return page.line(at: start - page.start)
        }
        let value = start == 0 ? source : source.attributedSubstring(from: NSRange(start..<source.length))
        let next = TextKitPage(value, start: start, width: width, lineLimit: lineLimit)
        page = next
        return next.line(at: 0)
    }

    static func prefixLength(for source: TypesettingInput, in container: PoText.Container) -> Int? {
        source.layoutPrefixLength(in: container)
    }

    func unwrappedLine(_ value: NSAttributedString) -> any ShapedLine {
        TextKitPage(value, start: 0, width: 1_000_000).line(at: 0)
    }

    func measureWidth(_ value: NSAttributedString) -> CGFloat {
        guard value.length > 0 else { return 0 }
        let line = unwrappedLine(value)
        return line.length == value.length ? line.width : .infinity
    }
}

/// Capture TextKit's resolved fallback fonts and positioned glyphs. The context
/// is only required by NSLayoutManager's drawing API. No page bitmap is allocated.
private final class GlyphCollector: NSLayoutManager {
    private var batches: [GlyphBatch] = []
    private lazy var scratch = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    override func showCGGlyphs(_ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<CGPoint>,
                               count glyphCount: Int, font: UIFont, textMatrix: CGAffineTransform,
                               attributes: [NSAttributedString.Key: Any], in context: CGContext) {
        guard glyphCount > 0 else { return }
        let ids = Array(UnsafeBufferPointer(start: glyphs, count: glyphCount))
        let points = UnsafeBufferPointer(start: positions, count: glyphCount).map { CGPoint(x: $0.x, y: -$0.y) }
        batches.append(GlyphBatch(font: font, glyphs: ids, positions: points))
    }

    func collect(_ range: NSRange, origin: CGPoint) -> [GlyphBatch] {
        UIGraphicsPushContext(scratch)
        defer {
            UIGraphicsPopContext()
            batches = []
        }
        drawGlyphs(forGlyphRange: range, at: origin)
        return batches
    }
}

private final class TextKitPage {
    let start: Int
    let storage = NSTextStorage()
    let manager = GlyphCollector()
    let container: NSTextContainer

    init(_ source: NSAttributedString, start: Int, width: CGFloat, lineLimit: Int? = nil) {
        self.start = start
        // A single native container can span many reader pages.
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        // Keep one line of context so native last-line behavior stays outside
        // the range handled by PoText's custom truncation.
        if let lineLimit, lineLimit > 0, lineLimit < source.length {
            container.maximumNumberOfLines = lineLimit + 1
        }
        container.lineBreakMode = .byWordWrapping
        manager.usesFontLeading = false
        manager.allowsNonContiguousLayout = false
        storage.addLayoutManager(manager)
        storage.setAttributedString(source)
        manager.addTextContainer(container)
    }

    func line(at index: Int) -> TextKitLine {
        guard index < storage.length else { return TextKitLine(page: self) }
        let glyph = manager.glyphIndexForCharacter(at: index)
        var glyphs = NSRange()
        let box = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs)
        guard glyphs.length > 0 else { return TextKitLine(page: self) }
        var used = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        // TextKit clamps a forced first attachment to the container width.
        // Its glyph location is the bottom of the cell, not the text baseline.
        let firstAttachment = storage.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment
        let ascent = manager.location(forGlyphAt: glyph).y + (firstAttachment?.bounds.minY ?? 0)
        if let firstAttachment { used.size.width = max(used.width, firstAttachment.bounds.width) }
        return TextKitLine(page: self, characters: characters, used: used, ascent: ascent,
                           descent: box.height - ascent)
    }
}

private struct TextKitLine: ShapedLine {
    let page: TextKitPage
    var characters = NSRange()
    var used = CGRect.zero
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var width: CGFloat { used.width }
    var length: Int { characters.length }

    func offset(alignment: NSTextAlignment, available: CGFloat) -> CGFloat {
        let extra = max(0, available - width)
        switch alignment {
        case .center: return extra / 2
        case .right: return extra
        case .natural:
            guard length > 0 else { return 0 }
            let glyph = page.manager.glyphIndexForCharacter(at: characters.location)
            var level: UInt8 = 0
            page.manager.getGlyphs(in: NSRange(location: glyph, length: 1), glyphs: nil, properties: nil,
                                   characterIndexes: nil, bidiLevels: &level)
            return level.isMultiple(of: 2) ? 0 : extra
        default: return 0
        }
    }

    // Ordinary LTR rows have a single, monotonic caret for each UTF-16
    // boundary. For composed sequences and bidi runs use glyph geometry below.
    private func insertionPoints() -> [CGFloat]? {
        let capacity = length + 1
        var positions = [CGFloat](repeating: 0, count: capacity)
        var indices = [Int](repeating: 0, count: capacity)
        let count = page.manager.getLineFragmentInsertionPoints(forCharacterAt: characters.location,
                                                               alternatePositions: false, inDisplayOrder: false,
                                                               positions: &positions, characterIndexes: &indices)
        // Wrapped lines may omit the final caret, which also starts the next
        // line. Resolve that last interval through the normal glyph path.
        guard count == capacity || count == length else { return nil }
        for i in 0..<count {
            guard indices[i] == characters.location + i,
                  i == 0 || positions[i] > positions[i - 1] else { return nil }
        }
        if count == length { positions.removeLast() }
        return positions
    }

    func fragments(rect: CGRect, baseline: CGFloat, start: Int, string: NSString) -> [GlyphFragment] {
        let manager = page.manager
        let storage = page.storage
        let delta = start - characters.location
        var fragments = [GlyphFragment]()
        let origin = CGPoint(x: -used.minX, y: -used.minY - ascent)
        let carets = insertionPoints()
        storage.enumerateAttributes(in: characters) { attributes, range, _ in
            guard let font = attributes[.font] as? UIFont else { return }
            let attachment = attributes[.attachment] as? NSTextAttachment
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            var clusters = [GlyphFragment.Cluster]()
            var bounds = CGRect.null
            var i = range.location
            while i < range.upperBound {
                let index = i - characters.location
                var box = CGRect.null
                let next: Int
                if let carets, index + 1 < carets.count, attachment == nil {
                    box = CGRect(x: carets[index], y: 0, width: carets[index + 1] - carets[index], height: rect.height)
                    next = i + 1
                } else {
                    let composed = string.rangeOfComposedCharacterSequence(at: page.start + i)
                    let end = min(range.upperBound, composed.upperBound - page.start)
                    var actual = NSRange()
                    let span = manager.glyphRange(forCharacterRange: NSRange(i..<end), actualCharacterRange: &actual)
                    next = min(range.upperBound, max(end, actual.upperBound))
                    // Ink bounds can extend far beyond Arabic glyph advances.
                    manager.enumerateEnclosingRects(forGlyphRange: span,
                                                     withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                     in: page.container) { region, _ in box = box.union(region) }
                    guard !box.isNull else { i = next; continue }
                }
                box.origin.x += rect.minX - used.minX
                box.origin.y = rect.minY
                box.size.height = rect.height
                if let attachment {
                    box.origin.y = baseline - attachment.bounds.maxY
                    box.size = attachment.bounds.size
                }
                bounds = bounds.union(box)
                clusters.append(.init(range: (delta + i)..<(delta + next), rect: box))
                i = next
            }
            guard !bounds.isNull else { return }
            let batches = attachment == nil ? manager.collect(glyphs, origin: origin) : []
            fragments.append(GlyphFragment(font: font, batches: batches,
                                           range: (range.location + delta)..<(range.upperBound + delta),
                                           rect: bounds, clusters: clusters.sorted { $0.rect.minX < $1.rect.minX }))
        }
        return fragments.sorted { $0.rect.minX < $1.rect.minX }
    }
}

import UIKit

/// Each request owns its typesetter and lines. Only copied, immutable glyph
/// fragments cross the boundary between layout, drawing and hit testing.
protocol LineTypesetter: SendableMetatype {
    init(source: NSAttributedString, lineLimit: Int?)
    static func prefixLength(for source: NSAttributedString, in container: TextContainer) -> Int?
    static func addAttachment(_ metrics: AttachmentMetrics, to attributes: inout [NSAttributedString.Key: Any])
    func line(at start: Int, width: CGFloat, byCharacter: Bool) -> any ShapedLine
    func unwrappedLine(_ value: NSAttributedString) -> any ShapedLine
    func measureWidth(_ value: NSAttributedString) -> CGFloat
}

extension NSAttributedString {
    /// Avoid shaping a long hidden paragraph. Budget two spare rows, using
    /// the first font only as a hint. Placement retries with the entire input
    /// when the actual line breaks consume this margin.
    func layoutPrefixLength(in container: TextContainer) -> Int? {
        let height = container.height - container.insets.top - container.insets.bottom
        let width = container.width - container.insets.left - container.insets.right
        guard length > 512, container.exclusions.isEmpty,
              width > 0, width.isFinite, height > 0,
              (container.lineLimit ?? Int.max) > 0, container.lineLimit != nil || height.isFinite,
              let font = attribute(.font, at: 0, effectiveRange: nil) as? UIFont else { return nil }
        let rows = min(CGFloat(container.lineLimit ?? Int.max), ceil(height / max(1, font.lineHeight)))
        let estimate = max(256, ceil((rows + 2) * (width / max(1, font.pointSize * 0.4) + 1)))
        guard estimate < CGFloat(length) / 2 else { return nil }
        let budget = Int(estimate)
        let utf16String = string as NSString
        var paragraphEnd = 0
        var boundary = 0
        var simple = true
        var hasLetter = false
        // Cut a complex paragraph only at a paragraph separator. Within
        // plain LTR prose, prefer a space or a boundary between ideographs.
        for (index, unit) in string.utf16.prefix(budget).enumerated() {
            switch unit {
            case 10, 0x2029:
                paragraphEnd = index + 1
                boundary = paragraphEnd
                simple = true
                hasLetter = false
            case 65...90, 97...122: hasLetter = true
            case 0x4E00...0x9FFF:
                hasLetter = true
                if simple { boundary = index + 1 }
            case 32:
                if simple && hasLetter { boundary = index + 1 }
            case 9, 13, 33...126: break
            default: simple = false
            }
        }
        if !simple { boundary = paragraphEnd }
        guard boundary >= budget / 2,
              utf16String.rangeOfComposedCharacterSequence(at: boundary - 1).upperBound == boundary else { return nil }
        return boundary
    }
}

protocol ShapedLine {
    var width: CGFloat { get }
    var ascent: CGFloat { get }
    var descent: CGFloat { get }
    var length: Int { get }
    func justified(to width: CGFloat) -> any ShapedLine
    func offset(alignment: NSTextAlignment, available: CGFloat) -> CGFloat
    func fragments(rect: CGRect, baseline: CGFloat, start: Int, string: NSString) -> [GlyphFragment]
}

extension ShapedLine {
    func justified(to width: CGFloat) -> any ShapedLine { self }

    func height(for style: PoText.ParagraphStyle) -> CGFloat {
        let multiple = style.lineHeightMultiple ?? 1
        return max(1, (ascent + descent) * (multiple > 0 ? multiple : 1))
    }
}

extension PoText.ParagraphStyle {
    func spacing(afterParagraph: Bool) -> CGFloat {
        max(0, lineSpacing ?? 0) + (afterParagraph ? max(0, paragraphSpacing ?? 0) : 0)
    }
}

final class AttachmentMetrics {
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    init(_ attachment: PoText.Attachment, font: UIFont) {
        width = attachment.size.width
        let height = attachment.size.height
        let top: CGFloat
        switch attachment.alignment {
        case .top: top = font.ascender
        case .center: top = (height + font.ascender + font.descender) / 2
        case .bottom: top = height + font.descender
        }
        ascent = max(0, min(height, top))
        descent = height - ascent
    }
}

extension PoText {
    func typesettingString(_ environment: TextEnvironment, using backend: any LineTypesetter.Type) -> NSAttributedString {
        let result = NSMutableAttributedString(string: string)
        for (index, run) in runs.enumerated() {
            let type = run.style.typography
            let font = (type.font ?? .system(size: 17)).resolve(in: environment.traits)
            // Keep paint and action boundaries even when adjacent fonts match.
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .init("PoText.Run"): index]
            attrs[.kern] = type.kern
            attrs[.baselineOffset] = type.baselineOffset
            let paragraph = run.style.paragraph
            if paragraph.writingDirection != nil || paragraph.wrapsByCharacter == true {
                let p = NSMutableParagraphStyle()
                p.baseWritingDirection = paragraph.writingDirection ?? .natural
                if paragraph.wrapsByCharacter == true { p.lineBreakMode = .byCharWrapping }
                attrs[.paragraphStyle] = p
            }
            if let attachment = run.attachment {
                backend.addAttachment(AttachmentMetrics(attachment, font: font), to: &attrs)
            }
            result.setAttributes(attrs, range: NSRange(run.range))
        }
        return result
    }
}

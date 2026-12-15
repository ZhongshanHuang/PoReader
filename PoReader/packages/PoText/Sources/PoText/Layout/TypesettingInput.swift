import UIKit

/// Local to a synchronous request. The source stays in document coordinates.
/// Only ranges the typesetter actually needs are bridged to Foundation.
struct TypesettingInput {
    let text: PoText
    let string: NSString
    let environment: PoText.Environment
    let backend: any LineTypesetter.Type
    let defaults: PoText.Style?

    init(_ text: PoText, environment: PoText.Environment, backend: any LineTypesetter.Type,
         defaults: PoText.Style? = nil) {
        self.text = text
        string = text.string as NSString
        self.environment = environment
        self.backend = backend
        self.defaults = defaults
    }

    func style(at offset: Int) -> PoText.Style {
        let local = text.runs[text.runIndex(at: offset)].style
        return defaults?.overlay(local) ?? local
    }

    /// Avoid shaping a long hidden paragraph. Budget two spare rows, using
    /// the first font only as a hint. Placement retries with the entire input
    /// when the actual line breaks consume this margin.
    func layoutPrefixLength(in container: PoText.Container) -> Int? {
        let length = text.utf16Count
        let height = container.height - container.insets.top - container.insets.bottom
        let width = container.width - container.insets.left - container.insets.right
        guard length > 512, container.exclusions.isEmpty,
              width > 0, width.isFinite, height > 0,
              (container.lineLimit ?? Int.max) > 0, container.lineLimit != nil || height.isFinite else { return nil }
        let font = (style(at: 0).typography.font ?? .system(size: 17)).resolve(in: environment.traits)
        let rows = min(CGFloat(container.lineLimit ?? Int.max), ceil(height / max(1, font.lineHeight)))
        let estimate = max(256, ceil((rows + 2) * (width / max(1, font.pointSize * 0.4) + 1)))
        guard estimate < CGFloat(length) / 2 else { return nil }
        let budget = Int(estimate)
        var paragraphEnd = 0
        var boundary = 0
        var simple = true
        var hasLetter = false
        // Cut a complex paragraph only at a paragraph separator. Within
        // plain LTR prose, prefer a space or a boundary between ideographs.
        for (index, unit) in text.string.utf16.prefix(budget).enumerated() {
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
              string.rangeOfComposedCharacterSequence(at: boundary - 1).upperBound == boundary else { return nil }
        return boundary
    }

    func attributedString(in requested: Range<Int>? = nil) -> NSAttributedString {
        let range = requested ?? 0..<text.utf16Count
        let value = range == 0..<text.utf16Count ? text.string : string.substring(with: NSRange(range))
        let result = NSMutableAttributedString(string: value)
        guard !range.isEmpty else { return result }
        let first = range.lowerBound == 0 ? 0 : text.runIndex(at: range.lowerBound)
        var previousFont: (PoText.Font?, UIFont)?
        for index in first..<text.runs.count {
            let run = text.runs[index]
            guard run.utf16Range.lowerBound < range.upperBound else { break }
            let style = defaults?.overlay(run.style) ?? run.style
            let type = style.typography
            let font: UIFont
            if let previousFont, previousFont.0 == type.font {
                font = previousFont.1
            } else {
                font = (type.font ?? .system(size: 17)).resolve(in: environment.traits)
                previousFont = (type.font, font)
            }
            // Keep paint and action boundaries even when adjacent fonts match.
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .init("PoText.Run"): index]
            attrs[.kern] = type.kern
            attrs[.baselineOffset] = type.baselineOffset
            let paragraph = style.paragraph
            if paragraph.writingDirection != nil || paragraph.wrapsByCharacter == true {
                let p = NSMutableParagraphStyle()
                p.baseWritingDirection = paragraph.writingDirection ?? .natural
                if paragraph.wrapsByCharacter == true { p.lineBreakMode = .byCharWrapping }
                attrs[.paragraphStyle] = p
            }
            if let attachment = run.attachment {
                backend.addAttachment(AttachmentMetrics(attachment, font: font), to: &attrs)
            }
            let local = run.utf16Range.clamped(to: range)
            result.setAttributes(attrs, range: NSRange(location: local.lowerBound - range.lowerBound, length: local.count))
        }
        return result
    }
}

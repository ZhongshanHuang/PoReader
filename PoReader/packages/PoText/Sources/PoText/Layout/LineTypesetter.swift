import UIKit

/// Each request owns its typesetter and lines. Only copied, immutable glyph
/// fragments cross the boundary between layout, drawing and hit testing.
protocol LineTypesetter: SendableMetatype {
    init(source: NSAttributedString, lineLimit: Int?)
    static func prefixLength(for source: TypesettingInput, in container: PoText.Container) -> Int?
    static func addAttachment(_ metrics: AttachmentMetrics, to attributes: inout [NSAttributedString.Key: Any])
    func line(at start: Int, width: CGFloat, byCharacter: Bool) -> any ShapedLine
    func unwrappedLine(_ value: NSAttributedString) -> any ShapedLine
    func measureWidth(_ value: NSAttributedString) -> CGFloat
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
    func typesettingString(_ environment: PoText.Environment, using backend: any LineTypesetter.Type) -> NSAttributedString {
        TypesettingInput(self, environment: environment, backend: backend).attributedString()
    }
}

import UIKit

private extension NSAttributedString.Key {
    static let attachmentInfo = Self("PoText.Attachment")
    static let border = Self("PoText.Border")
    static let blockBorder = Self("PoText.BlockBorder")
    static let dynamicFont = Self("PoText.DynamicFont")
}

private extension PoText.Attachment {
    // Foundation values can outlive the UI. Exchange geometry without retaining factories.
    var foundationValue: Self {
        switch content {
        case .image, .placeholder: self
        case .view, .layer: Self(.placeholder, size: size, alignment: alignment)
        }
    }
}

extension PoText {
    public init(_ value: AttributedString) { self.init(NSAttributedString(value)) }

    /// Imports only known attributes. Arbitrary references never enter the model.
    public init(_ value: NSAttributedString) {
        var runs = [Run]()
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length)) { attrs, range, _ in
            var style = Style()
            if let raw = attrs[.dynamicFont] as? String {
                style.typography.font = .dynamic(.init(rawValue: raw))
            } else if let font = attrs[.font] as? UIFont {
                style.typography.font = .fixed(font)
            }
            style.typography.kern = attrs[.kern] as? CGFloat
            style.typography.baselineOffset = attrs[.baselineOffset] as? CGFloat
            if let p = attrs[.paragraphStyle] as? NSParagraphStyle {
                style.paragraph.alignment = p.alignment
                if p.lineBreakMode == .byCharWrapping { style.paragraph.wrapsByCharacter = true }
                style.paragraph.lineSpacing = p.lineSpacing
                style.paragraph.paragraphSpacing = p.paragraphSpacing
                style.paragraph.lineHeightMultiple = p.lineHeightMultiple
                style.paragraph.writingDirection = p.baseWritingDirection
            }
            style.paint.foreground = attrs[.foregroundColor] as? UIColor
            style.paint.background = attrs[.backgroundColor] as? UIColor
            style.paint.strokeWidth = attrs[.strokeWidth] as? CGFloat
            style.paint.strokeColor = attrs[.strokeColor] as? UIColor
            style.paint.border = attrs[.border] as? TextBorder
            style.paint.blockBorder = attrs[.blockBorder] as? TextBorder
            if let shadow = attrs[.shadow] as? NSShadow { style.paint.shadow = TextShadow(nsShadow: shadow) }
            if let raw = attrs[.underlineStyle] as? Int {
                style.paint.underline = Decoration(style: .init(rawValue: raw), color: attrs[.underlineColor] as? UIColor)
            }
            if let raw = attrs[.strikethroughStyle] as? Int {
                style.paint.strikethrough = Decoration(style: .init(rawValue: raw), color: attrs[.strikethroughColor] as? UIColor)
            }
            let url = attrs[.link] as? URL ?? (attrs[.link] as? String).flatMap { URL(string: $0) }
            var attachment = (attrs[.attachmentInfo] as? Attachment)?.foundationValue
            if attachment == nil, let native = attrs[.attachment] as? NSTextAttachment, let image = native.image {
                attachment = Attachment(.image(image), size: native.bounds.isEmpty ? image.size : native.bounds.size)
            }
            let start = range.location
            for index in stride(from: start, to: range.upperBound, by: attachment == nil ? range.length : 1) {
                let end = attachment == nil ? range.upperBound : index + 1
                runs.append(Run(range: index..<end, style: style, action: url.map { Action(link: $0) }, attachment: attachment))
            }
        }
        self.init(string: value.string, runs: runs)
    }

    public var attributedString: AttributedString { AttributedString(nsAttributedString) }

    public var nsAttributedString: NSAttributedString {
        let result = NSMutableAttributedString(string: string)
        for run in runs {
            let style = run.style
            let paint = style.paint
            var attrs = [NSAttributedString.Key: Any]()
            attrs[.font] = style.typography.font?.resolve(in: .current)
            if case .dynamic(let name) = style.typography.font { attrs[.dynamicFont] = name.rawValue }
            attrs[.kern] = style.typography.kern
            attrs[.baselineOffset] = style.typography.baselineOffset
            if style.paragraph != ParagraphStyle() {
                let p = NSMutableParagraphStyle()
                p.alignment = style.paragraph.alignment ?? .natural
                if style.paragraph.wrapsByCharacter == true { p.lineBreakMode = .byCharWrapping }
                p.baseWritingDirection = style.paragraph.writingDirection ?? .natural
                p.lineSpacing = style.paragraph.lineSpacing ?? 0
                p.paragraphSpacing = style.paragraph.paragraphSpacing ?? 0
                p.lineHeightMultiple = style.paragraph.lineHeightMultiple ?? 0
                attrs[.paragraphStyle] = p.copy()
            }
            attrs[.foregroundColor] = paint.foreground
            attrs[.backgroundColor] = paint.background
            attrs[.strokeWidth] = paint.strokeWidth
            attrs[.strokeColor] = paint.strokeColor
            attrs[.shadow] = paint.shadow?.nsShadow
            attrs[.underlineStyle] = paint.underline?.style.rawValue
            attrs[.underlineColor] = paint.underline?.color
            attrs[.strikethroughStyle] = paint.strikethrough?.style.rawValue
            attrs[.strikethroughColor] = paint.strikethrough?.color
            attrs[.border] = paint.border
            attrs[.blockBorder] = paint.blockBorder
            attrs[.link] = run.action?.link
            attrs[.attachmentInfo] = run.attachment?.foundationValue
            if let attachment = run.attachment, case .image(let image) = attachment.content {
                let native = NSTextAttachment()
                native.image = image
                native.bounds = CGRect(origin: .zero, size: attachment.size)
                attrs[.attachment] = native
            }
            result.setAttributes(attrs, range: NSRange(run.range))
        }
        return NSAttributedString(attributedString: result)
    }
}

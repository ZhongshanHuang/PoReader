import UIKit

extension PoText {
    public enum Font: Hashable, Sendable {
        case fixed(UIFont)
        case dynamic(UIFont.TextStyle)

        public static let body = Self.dynamic(.body)
        public static let headline = Self.dynamic(.headline)
        public static func system(size: CGFloat) -> Self { .fixed(.systemFont(ofSize: size)) }
        public static func bold(size: CGFloat) -> Self { .fixed(.boldSystemFont(ofSize: size)) }

        func resolve(in traits: UITraitCollection) -> UIFont {
            switch self {
            case .fixed(let font): font
            case .dynamic(let style): UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
            }
        }
    }

    public struct Typography: Hashable, Sendable {
        public var font: Font?
        public var kern: CGFloat?
        public var baselineOffset: CGFloat?
        public init() {}
    }

    public struct ParagraphStyle: Hashable, Sendable {
        public var alignment: NSTextAlignment?
        public var wrapsByCharacter: Bool?
        public var lineSpacing: CGFloat?
        public var paragraphSpacing: CGFloat?
        public var lineHeightMultiple: CGFloat?
        public var writingDirection: NSWritingDirection?
        public init() {}
    }

    public struct Decoration: Hashable, Sendable {
        public var style: NSUnderlineStyle
        public var color: UIColor?
    }

    public struct Paint: Hashable, Sendable {
        public var foreground: UIColor?
        public var background: UIColor?
        public var strokeWidth: CGFloat?
        public var strokeColor: UIColor?
        public var shadow: TextShadow?
        public var underline: Decoration?
        public var strikethrough: Decoration?
        public var border: TextBorder?
        public var blockBorder: TextBorder?
        public init() {}
    }

    public struct Style: Hashable, Sendable {
        public var typography = Typography()
        public var paragraph = ParagraphStyle()
        public var paint = Paint()

        public init(font: Font? = nil, color: UIColor? = nil) {
            typography.font = font
            paint.foreground = color
        }

        public static let body = Self(font: .body, color: .label)
        public static let headline = Self(font: .headline, color: .label)

        /// A missing property inherits the corresponding base value, including within paragraphs.
        func overlay(_ local: Self) -> Self {
            var result = self
            func merge<T>(_ key: WritableKeyPath<Self, T?>) {
                if let value = local[keyPath: key] { result[keyPath: key] = value }
            }
            merge(\.typography.font)
            merge(\.typography.kern)
            merge(\.typography.baselineOffset)
            merge(\.paragraph.alignment)
            merge(\.paragraph.wrapsByCharacter)
            merge(\.paragraph.lineSpacing)
            merge(\.paragraph.paragraphSpacing)
            merge(\.paragraph.lineHeightMultiple)
            merge(\.paragraph.writingDirection)
            merge(\.paint.foreground)
            merge(\.paint.background)
            merge(\.paint.strokeWidth)
            merge(\.paint.strokeColor)
            merge(\.paint.shadow)
            merge(\.paint.underline)
            merge(\.paint.strikethrough)
            merge(\.paint.border)
            merge(\.paint.blockBorder)
            return result
        }
    }
}

/// Shared modifiers for a reusable style and a styled fragment.
public protocol PoTextStyling {
    func updatingStyle(_ update: (inout PoText.Style) -> Void) -> Self
}

extension PoText.Style: PoTextStyling {
    public func updatingStyle(_ update: (inout Self) -> Void) -> Self {
        var copy = self
        update(&copy)
        return copy
    }
}

extension PoTextStyling {
    public func font(_ font: PoText.Font) -> Self { updatingStyle { $0.typography.font = font } }
    public func font(_ font: UIFont) -> Self { self.font(.fixed(font)) }
    public func kern(_ value: CGFloat) -> Self { updatingStyle { $0.typography.kern = value } }
    public func baselineOffset(_ value: CGFloat) -> Self { updatingStyle { $0.typography.baselineOffset = value } }
    public func foregroundColor(_ color: UIColor) -> Self { updatingStyle { $0.paint.foreground = color } }
    public func backgroundColor(_ color: UIColor) -> Self { updatingStyle { $0.paint.background = color } }
    public func lineSpacing(_ value: CGFloat) -> Self { updatingStyle { $0.paragraph.lineSpacing = value } }
    public func alignment(_ value: NSTextAlignment) -> Self { updatingStyle { $0.paragraph.alignment = value } }
    public func underline(_ style: NSUnderlineStyle = .single, color: UIColor? = nil) -> Self {
        updatingStyle { $0.paint.underline = .init(style: style, color: color) }
    }
    public func strikethrough(_ style: NSUnderlineStyle = .single, color: UIColor? = nil) -> Self {
        updatingStyle { $0.paint.strikethrough = .init(style: style, color: color) }
    }
    public func stroke(width: CGFloat, color: UIColor) -> Self {
        updatingStyle { $0.paint.strokeWidth = width; $0.paint.strokeColor = color }
    }
    public func shadow(color: UIColor, offset: CGSize, blur: CGFloat) -> Self {
        updatingStyle { $0.paint.shadow = TextShadow(color: color, offset: offset, blur: blur) }
    }
    public func textBorder(_ border: TextBorder) -> Self { updatingStyle { $0.paint.border = border } }
    public func textBlockBorder(_ border: TextBorder) -> Self { updatingStyle { $0.paint.blockBorder = border } }
}

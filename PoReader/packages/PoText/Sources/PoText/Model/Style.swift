import UIKit

// Keep the common paint small. The indirect case allocates only for an actual
// effect. Copies share immutable storage and nested writes replace the value.
private enum IndirectEffect<Value: Hashable & Sendable>: Hashable, Sendable {
    case none
    indirect case some(Value)

    init() { self = .none }

    var value: Value? {
        get {
            if case .some(let value) = self { return value }
            return nil
        }
        set { self = newValue.map(Self.some) ?? .none }
    }
}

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
        private var shadowStorage = IndirectEffect<PoText.Shadow>()
        public var shadow: PoText.Shadow? {
            get { shadowStorage.value }
            set { shadowStorage.value = newValue }
        }
        public var underline: Decoration?
        public var strikethrough: Decoration?
        private var borderStorage = IndirectEffect<PoText.Border>()
        public var border: PoText.Border? {
            get { borderStorage.value }
            set { borderStorage.value = newValue }
        }
        private var blockBorderStorage = IndirectEffect<PoText.Border>()
        public var blockBorder: PoText.Border? {
            get { blockBorderStorage.value }
            set { blockBorderStorage.value = newValue }
        }
        public init() {}

        fileprivate mutating func merge(_ local: Self) {
            if let value = local.foreground { foreground = value }
            if let value = local.background { background = value }
            if let value = local.strokeWidth { strokeWidth = value }
            if let value = local.strokeColor { strokeColor = value }
            if let value = local.underline { underline = value }
            if let value = local.strikethrough { strikethrough = value }
            if case .some = local.shadowStorage { shadowStorage = local.shadowStorage }
            if case .some = local.borderStorage { borderStorage = local.borderStorage }
            if case .some = local.blockBorderStorage { blockBorderStorage = local.blockBorderStorage }
        }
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
            if let value = local.typography.font { result.typography.font = value }
            if let value = local.typography.kern { result.typography.kern = value }
            if let value = local.typography.baselineOffset { result.typography.baselineOffset = value }
            if let value = local.paragraph.alignment { result.paragraph.alignment = value }
            if let value = local.paragraph.wrapsByCharacter { result.paragraph.wrapsByCharacter = value }
            if let value = local.paragraph.lineSpacing { result.paragraph.lineSpacing = value }
            if let value = local.paragraph.paragraphSpacing { result.paragraph.paragraphSpacing = value }
            if let value = local.paragraph.lineHeightMultiple { result.paragraph.lineHeightMultiple = value }
            if let value = local.paragraph.writingDirection { result.paragraph.writingDirection = value }
            result.paint.merge(local.paint)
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
    public func shadow(_ shadow: PoText.Shadow) -> Self {
        updatingStyle { $0.paint.shadow = shadow }
    }
    public func shadow(color: UIColor, offset: CGSize, blur: CGFloat) -> Self {
        shadow(PoText.Shadow(color: color, offset: offset, blur: blur))
    }
    public func textBorder(_ border: PoText.Border) -> Self { updatingStyle { $0.paint.border = border } }
    public func textBlockBorder(_ border: PoText.Border) -> Self { updatingStyle { $0.paint.blockBorder = border } }
}

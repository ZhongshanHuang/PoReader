import UIKit

extension PoLabel {
    /// Defaults fill missing attributes. Set a property to nil to clear its override.
    public var font: PoText.Font? {
        get { defaultStyle.typography.font }
        set { defaultStyle.typography.font = newValue }
    }

    public var textColor: UIColor? {
        get { defaultStyle.paint.foreground }
        set { defaultStyle.paint.foreground = newValue }
    }

    public var textAlignment: NSTextAlignment {
        get { defaultStyle.paragraph.alignment ?? .natural }
        set { defaultStyle.paragraph.alignment = newValue }
    }

    @discardableResult public func lineLimit(_ count: Int?) -> Self { lineLimit = count; return self }
    @discardableResult public func alignment(_ value: NSTextAlignment) -> Self { textAlignment = value; return self }
    @discardableResult public func verticalAlignment(_ value: PoText.VerticalAlignment) -> Self { verticalAlignment = value; return self }
    @discardableResult public func font(_ value: PoText.Font) -> Self { font = value; return self }
    @discardableResult public func foregroundColor(_ value: UIColor) -> Self { textColor = value; return self }
    @discardableResult public func truncation(_ value: PoText.Container.Truncation) -> Self {
        configuration.truncation = value
        return self
    }
}

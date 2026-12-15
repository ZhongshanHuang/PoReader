import UIKit

extension PoText {
    // MARK: - LineStyle

    public struct LineStyle: OptionSet, Hashable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        // basic style (bitmask: 0xFF)
        public static let styleMask: LineStyle = LineStyle(rawValue: 0xFF)
        public static let single: LineStyle = LineStyle(rawValue: 0x01) //(──────)
        public static let thick: LineStyle = LineStyle(rawValue: 0x02)  //(━━━━━━)
        public static let double: LineStyle = LineStyle(rawValue: 0x09) //(══════)

        // style pattern (bitmask: 0xF00) must work with (single|double|thick) together
        public static let patternMask = LineStyle(rawValue: 0xF00)
        public static let patternDot = LineStyle(rawValue: 0x100)           //(‑ ‑ ‑ ‑ ‑)
        public static let patternDash = LineStyle(rawValue: 0x200)          //(— — — — —)
        public static let patternDashDot = LineStyle(rawValue: 0x300)       //(— ‑ — ‑ —)
        public static let patternDashDotDot = LineStyle(rawValue: 0x400)    //(— ‑ ‑ — ‑)
        public static let patternCircleDot = LineStyle(rawValue: 0x900)     //(•••••••••)
    }


    // MARK: - Border

    public struct Border: Hashable, Sendable {
        public var lineStyle: LineStyle = .single
        public var strokeWidth: CGFloat = 0
        public var strokeColor: UIColor?
        public var lineJoin: CGLineJoin = .miter
        public var fillColor: UIColor?
        public var insets: UIEdgeInsets = .zero
        public var cornerRadius: CGFloat = 0
        public var shadow: Shadow?

        public init(lineStyle: LineStyle = .single,
                    lineWidth: CGFloat,
                    strokeColor: UIColor,
                    lineJoin: CGLineJoin = .miter,
                    cornerRadius: CGFloat = 0,
                    insets: UIEdgeInsets = .zero,
                    shadow: Shadow? = nil) {
            self.lineStyle = lineStyle
            self.strokeWidth = lineWidth
            self.strokeColor = strokeColor
            self.lineJoin = lineJoin
            self.cornerRadius = cornerRadius
            self.insets = insets
            self.shadow = shadow
        }

        public init(fillColor: UIColor,
                    cornerRadius: CGFloat = 0,
                    insets: UIEdgeInsets = UIEdgeInsets(top: -2, left: 0, bottom: 0, right: -2),
                    shadow: Shadow? = nil) {
            self.fillColor = fillColor
            self.cornerRadius = cornerRadius
            self.insets = insets
            self.shadow = shadow
        }

        public init(lineStyle: LineStyle = .single,
                    lineWidth: CGFloat,
                    strokeColor: UIColor,
                    lineJoin: CGLineJoin = .miter,
                    fillColor: UIColor,
                    cornerRadius: CGFloat = 0, insets: UIEdgeInsets = .zero, shadow: Shadow? = nil) {
            self.lineStyle = lineStyle
            self.strokeWidth = lineWidth
            self.strokeColor = strokeColor
            self.lineJoin = lineJoin
            self.fillColor = fillColor
            self.cornerRadius = cornerRadius
            self.insets = insets
            self.shadow = shadow
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(lineStyle)
            hasher.combine(strokeWidth)
            hasher.combine(strokeColor)
            hasher.combine(lineJoin)
            hasher.combine(fillColor)
            hasher.combine(insets.top)
            hasher.combine(insets.left)
            hasher.combine(insets.bottom)
            hasher.combine(insets.right)
            hasher.combine(cornerRadius)
            hasher.combine(shadow)
        }
    }

    // MARK: - Shadow

    public struct Shadow: Hashable, Sendable {
        public let color: UIColor
        public let offset: CGSize
        public let blur: CGFloat
        public let blendMode: CGBlendMode

        public var nsShadow: NSShadow {
            let shadow = NSShadow()
            shadow.shadowOffset = offset
            shadow.shadowBlurRadius = blur
            shadow.shadowColor = color
            return shadow
        }

        public init(color: UIColor = UIColor(white: 0, alpha: 0.333333), offset: CGSize = .zero, blur: CGFloat = 0, blendMode: CGBlendMode = .normal) {
            self.color = color
            self.offset = offset
            self.blur = blur
            self.blendMode = blendMode
        }

        public init(nsShadow: NSShadow) {
            self.offset = nsShadow.shadowOffset
            self.blur = nsShadow.shadowBlurRadius
            if let shadowColor = nsShadow.shadowColor {
                if shadowColor is UIColor {
                    self.color = (shadowColor as! UIColor)
                } else if CFGetTypeID(shadowColor as CFTypeRef) == CGColor.typeID {
                    self.color = UIColor(cgColor: shadowColor as! CGColor)
                } else {
                    self.color = UIColor(white: 0, alpha: 0.333333)
                }
            } else {
                self.color = UIColor(white: 0, alpha: 0.333333)
            }
            self.blendMode = .normal
        }

    }

    public enum VerticalAlignment: CaseIterable, Sendable {
        case top
        case center
        case bottom
    }
}

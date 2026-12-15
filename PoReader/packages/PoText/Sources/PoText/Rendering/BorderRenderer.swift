import UIKit

enum BorderRenderer {
    static func drawBorderRects(in context: CGContext, border: TextBorder, rects: [CGRect]) {
        if rects.isEmpty { return }
        let shouldStroke = border.strokeColor != nil && (border.lineStyle.rawValue & TextLineStyle.styleMask.rawValue) > 0 && border.strokeWidth > 0
        if border.fillColor == nil && !shouldStroke { return }

        let preparedRects = rects.map { $0.inset(by: border.insets) }

        var isShadowWork = false
        if let shadow = border.shadow {
            isShadowWork = true
            context.saveGState()
            let shadowColor: CGColor = shadow.color.cgColor
            context.setShadow(offset: shadow.offset, blur: shadow.blur, color: shadowColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        if let fillColor = border.fillColor {
            context.setFillColor(fillColor.cgColor)
            addRoundedRectPaths(to: context, rects: preparedRects, cornerRadius: border.cornerRadius)
            context.fillPath()
        }

        // 只有style的时候才画线，单独设置pattern不进行绘画
        if let strokeColor = border.strokeColor, shouldStroke {

            //------------------------- single line -------------------------//
            context.saveGState()
            addOuterStrokeClip(to: context,
                               rects: preparedRects,
                               cornerRadius: border.cornerRadius,
                               strokeWidth: border.strokeWidth)
            context.setStrokeColor(strokeColor.cgColor)
            context.setLineWidth(border.strokeWidth)
            context.setLineCap(.butt)
            context.setLineJoin(.miter)

            if (border.lineStyle.rawValue & TextLineStyle.patternMask.rawValue) > 0 {
                setLinePattern(in: context, style: border.lineStyle, width: border.strokeWidth, phase: 0)
            }

            var inset = -border.strokeWidth * 0.5
            if (border.lineStyle.rawValue & TextLineStyle.styleMask.rawValue) == TextLineStyle.thick.rawValue {
                inset *= 2
                context.setLineWidth(border.strokeWidth * 2)
            }
            var radiusDelta = -inset
            if border.cornerRadius <= 0 {
                radiusDelta = 0
            }
            context.setLineJoin(border.lineJoin)
            for var rect in preparedRects {
                rect = rect.insetBy(dx: inset, dy: inset)
                let corner = border.cornerRadius + radiusDelta
                addBorderPath(to: context, rect: rect, cornerRadius: corner)
            }
            context.strokePath()
            context.restoreGState()

            //------------------------- second line -------------------------//
            if (border.lineStyle.rawValue & TextLineStyle.styleMask.rawValue) == TextLineStyle.double.rawValue {
                context.saveGState()
                var inset = -border.strokeWidth * 2
                addOuterStrokeClip(to: context,
                                   rects: preparedRects,
                                   cornerRadius: border.cornerRadius + 2 * border.strokeWidth,
                                   strokeWidth: border.strokeWidth,
                                   rectInset: inset)
                context.setStrokeColor(strokeColor.cgColor)
                context.setLineWidth(border.strokeWidth)
                setLinePattern(in: context, style: border.lineStyle, width: border.strokeWidth, phase: 0)
                context.setLineJoin(border.lineJoin)
                inset = -border.strokeWidth * 2.5
                radiusDelta = border.strokeWidth * 2
                if border.cornerRadius <= 0 {
                    radiusDelta = 0
                }
                for var rect in preparedRects {
                    rect = rect.insetBy(dx: inset, dy: inset)
                    let corner = border.cornerRadius + radiusDelta
                    addBorderPath(to: context, rect: rect, cornerRadius: corner)
                }
                context.strokePath()
                context.restoreGState()
            }
        }

        if isShadowWork {
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private static func addRoundedRectPaths(to context: CGContext, rects: [CGRect], cornerRadius: CGFloat) {
        for rect in rects {
            addBorderPath(to: context, rect: rect, cornerRadius: cornerRadius)
        }
    }

    private static func addOuterStrokeClip(to context: CGContext, rects: [CGRect], cornerRadius: CGFloat, strokeWidth: CGFloat, rectInset: CGFloat = 0) {
        for var rect in rects {
            if rectInset != 0 {
                rect = rect.insetBy(dx: rectInset, dy: rectInset)
            }
            let bounds = rect.insetBy(dx: -2 * strokeWidth, dy: -2 * strokeWidth)
            context.addRect(bounds)
            addBorderPath(to: context, rect: rect, cornerRadius: cornerRadius)
        }
        context.clip(using: .evenOdd)
    }

    private static func addBorderPath(to context: CGContext, rect: CGRect, cornerRadius: CGFloat) {
        if cornerRadius <= 0 {
            context.addRect(rect)
        } else {
            let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
            context.addPath(path)
        }
    }

    private static func setLinePattern(in context: CGContext, style: TextLineStyle, width: CGFloat, phase: CGFloat) {
        let dash: CGFloat = 12
        let dot: CGFloat = 5
        let space: CGFloat = 3
        var lengths = [CGFloat]()
        let pattern = style.rawValue & TextLineStyle.patternMask.rawValue

        if pattern == TextLineStyle.patternDot.rawValue {
            lengths = [width * dot, width * space]
        } else if pattern == TextLineStyle.patternDash.rawValue {
            lengths = [width * dash, width * space]
        } else if pattern == TextLineStyle.patternDashDot.rawValue {
            lengths = [width * dash, width * space, width * dot, width * space]
        } else if pattern == TextLineStyle.patternDashDotDot.rawValue {
            lengths = [width * dash, width * space,width * dot, width * space, width * dot, width * space]
        } else if pattern == TextLineStyle.patternCircleDot.rawValue {
            lengths = [width * 0, width * space]
            context.setLineCap(.round)
            context.setLineJoin(.round)
        }

        context.setLineDash(phase: phase, lengths: lengths)
    }
}

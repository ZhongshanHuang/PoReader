import UIKit

extension CGContext {
    /// Keep the foreground in its original blend mode. Only non-normal shadows
    /// need an isolated pass. The normal path uses Core Graphics directly.
    func drawWithShadow(_ shadow: PoText.Shadow?, grouped: Bool = false, draw: () -> Void) {
        guard let shadow else { draw(); return }
        saveGState()
        if shadow.blendMode != .normal {
            setBlendMode(shadow.blendMode)
            beginTransparencyLayer(auxiliaryInfo: nil)
        }
        saveGState()
        setShadow(offset: shadow.offset, blur: shadow.blur, color: shadow.color.cgColor)
        if grouped { beginTransparencyLayer(auxiliaryInfo: nil) }
        draw()
        if grouped { endTransparencyLayer() }
        restoreGState()
        if shadow.blendMode != .normal {
            // Knock out the casting shape before compositing the shadow.
            setBlendMode(.destinationOut)
            draw()
            endTransparencyLayer()
        }
        restoreGState()
        if shadow.blendMode != .normal { draw() }
    }
}

import UIKit

@MainActor
final class AttachmentHost {
    @MainActor enum Object {
        case view(UIView)
        case layer(CALayer)

        func place(in parent: UIView, rect: CGRect) {
            switch self {
            case .view(let view):
                if view.superview !== parent { parent.addSubview(view) }
                view.frame = rect
            case .layer(let layer):
                if layer.superlayer !== parent.layer { parent.layer.addSublayer(layer) }
                layer.frame = rect
            }
        }

        func remove(from parent: UIView) {
            switch self {
            case .view(let view):
                if view.superview === parent { view.removeFromSuperview() }
            case .layer(let layer):
                if layer.superlayer === parent.layer { layer.removeFromSuperlayer() }
            }
        }
    }

    private struct Key: Hashable {
        let content: PoText.Attachment.Content
        let position: PoText.Position
    }

    private var mounted: [Key: Object] = [:]

    func update(_ snapshot: DisplaySnapshot?, in parent: UIView) {
        var next = [Key: Object]()
        if let snapshot {
            for placement in snapshot.attachments {
                let key = Key(content: placement.attachment.content, position: placement.position)
                let object: Object
                switch key.content {
                case .view(let factory):
                    object = mounted.removeValue(forKey: key) ?? .view(factory.make())
                case .layer(let factory):
                    object = mounted.removeValue(forKey: key) ?? .layer(factory.make())
                case .image, .placeholder:
                    continue
                }
                object.place(in: parent, rect: placement.rect.offsetBy(dx: snapshot.origin.x, dy: snapshot.origin.y))
                next[key] = object
            }
        }
        for object in mounted.values { object.remove(from: parent) }
        mounted = next
    }
}

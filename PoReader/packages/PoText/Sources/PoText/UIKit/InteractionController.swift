import UIKit

@MainActor
final class InteractionController {
    private enum State {
        case idle
        case pressing(PoText.Hit, CGPoint)
        case consumed
    }

    private weak var label: PoLabel?
    private var state = State.idle
    private var timer: Task<Void, Never>?
    private let highlight = CAShapeLayer()

    func begin(_ point: CGPoint, label: PoLabel, snapshot: DisplaySnapshot?) -> Bool {
        cancel()
        guard let snapshot, let hit = snapshot.hitTest(point), let action = hit.action,
              action.tap != nil || action.longPress != nil || (action.link != nil && label.onOpenURL != nil) else { return false }
        self.label = label
        state = .pressing(hit, point)
        let path = CGMutablePath()
        for rect in snapshot.layout.rects(forUTF16Range: hit.utf16Range, in: hit.position.origin) {
            path.addRoundedRect(in: rect.offsetBy(dx: snapshot.origin.x, dy: snapshot.origin.y),
                                cornerWidth: 3, cornerHeight: 3)
        }
        highlight.path = path
        highlight.fillColor = (action.highlight ?? UIColor.label.withAlphaComponent(0.14)).cgColor
        label.layer.addSublayer(highlight)

        if action.longPress != nil {
            timer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                self?.fireLongPress()
            }
        }
        return true
    }

    private var activeContext: PoLabel.ActionContext? {
        guard case .pressing(let hit, _) = state, let label, let layout = label.displayedLayout else { return nil }
        return .init(label: label, hit: hit, text: layout.content(hit.position.origin))
    }

    func fireLongPress() {
        guard let context = activeContext, let handler = context.hit.action?.longPress else { return }
        state = .consumed
        handler.perform(context)
    }

    func move(_ point: CGPoint) {
        guard case .pressing(_, let start) = state else { return }
        if hypot(point.x - start.x, point.y - start.y) > 9 { cancel() }
    }

    func end() {
        guard let context = activeContext else {
            cancel()
            return
        }
        cancel()
        context.activate()
    }

    func cancel() {
        timer?.cancel()
        timer = nil
        highlight.removeFromSuperlayer()
        state = .idle
    }
}

extension PoLabel.ActionContext {
    @MainActor @discardableResult
    func activate() -> Bool {
        if let tap = hit.action?.tap {
            tap.perform(self)
        } else if let url = hit.action?.link, let open = label.onOpenURL {
            open(url)
        } else {
            return false
        }
        return true
    }
}

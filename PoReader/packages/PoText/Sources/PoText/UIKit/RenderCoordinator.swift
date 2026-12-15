import UIKit

struct DisplaySnapshot: Sendable {
    let layout: TextLayout
    enum Surface: Sendable {
        case bitmap(UIImage)
        case tiled(TextRenderer.TileMetrics)
    }

    let surface: Surface
    var image: UIImage? {
        if case .bitmap(let image) = surface { return image }
        return nil
    }
    let origin: CGPoint
    let attachments: [AttachmentPlacement]

    func hitTest(_ point: CGPoint) -> TextHit? {
        layout.hitTest(CGPoint(x: point.x - origin.x, y: point.y - origin.y))
    }
}

struct RenderRequest: Sendable {
    let engine: TextLayoutEngine
    let text: PoText
    let container: TextContainer
    let environment: TextEnvironment
    let alignment: TextVerticalAlignment
    let cached: TextLayout?

    var size: CGSize { CGSize(width: container.width, height: container.height) }

    var needsTiles: Bool { TextRenderer.exceedsBitmapLimit(size, scale: environment.scale) }

    func render() -> DisplaySnapshot? {
        let layout = cached ?? engine.layoutForWorker(text, in: container, environment: environment)
        guard !Task.isCancelled else { return nil }
        let extra = max(0, size.height - layout.size.height)
        let y: CGFloat = switch alignment {
        case .top: 0
        case .center: extra / 2
        case .bottom: extra
        }
        let origin = CGPoint(x: 0, y: y)
        let surface: DisplaySnapshot.Surface
        if needsTiles {
            surface = .tiled(.init(layout))
        } else {
            guard let image = TextRenderer().image(layout, size: size, origin: origin) else { return nil }
            surface = .bitmap(image)
        }
        guard !Task.isCancelled else { return nil }
        return DisplaySnapshot(layout: layout, surface: surface, origin: origin, attachments: layout.attachments)
    }
}

@MainActor
final class RenderCoordinator {
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
    }

    func submit(_ request: RenderRequest, async: Bool,
                commit: @escaping @MainActor (DisplaySnapshot?) -> Void) {
        cancel()
        guard !request.text.runs.isEmpty, request.size.width > 0, request.size.height > 0,
              request.size.width.isFinite, request.size.height.isFinite else {
            commit(nil)
            return
        }
        guard async else { commit(request.render()); return }
        let revision = generation
        task = Task(priority: .userInitiated) { [weak self] in
            do {
                let snapshot = try await RenderScheduler.shared.perform(
                    size: request.needsTiles ? .zero : request.size, scale: request.environment.scale, visible: true
                ) { request.render() }
                guard let self, self.generation == revision, !Task.isCancelled else { return }
                self.task = nil
                commit(snapshot)
            } catch {
                // Cancelled work never changes the committed snapshot.
            }
        }
    }
}

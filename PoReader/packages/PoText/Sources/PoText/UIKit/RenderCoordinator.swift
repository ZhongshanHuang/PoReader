import UIKit

struct DisplaySnapshot: Sendable {
    let layout: PoText.Layout
    enum Surface: Sendable {
        case bitmap(UIImage)
        case tiled(PoText.Renderer.TileMetrics)
    }

    let surface: Surface
    var image: UIImage? {
        if case .bitmap(let image) = surface { return image }
        return nil
    }
    let origin: CGPoint
    let attachments: [PoText.AttachmentPlacement]

    func hitTest(_ point: CGPoint) -> PoText.Hit? {
        layout.hitTest(CGPoint(x: point.x - origin.x, y: point.y - origin.y))
    }
}

struct RenderRequest: Sendable {
    let engine: PoText.LayoutEngine
    let text: PoText
    let defaults: PoText.Style
    let container: PoText.Container
    let environment: PoText.Environment
    let alignment: PoText.VerticalAlignment
    let cached: PoText.Layout?

    var size: CGSize { CGSize(width: container.width, height: container.height) }

    var needsTiles: Bool { PoText.Renderer.exceedsBitmapLimit(size, scale: environment.scale) }

    func render() -> DisplaySnapshot? {
        // Merge on the render worker. Synchronous size queries only resolve
        // attributes for the ranges they actually measure.
        let content = text.resolvingDefaults(defaults)
        let layout = cached?.restyled(content, environment: environment)
            ?? engine.layoutForWorker(content, in: container, environment: environment)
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
            guard let image = PoText.Renderer().image(layout, size: size, origin: origin) else { return nil }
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

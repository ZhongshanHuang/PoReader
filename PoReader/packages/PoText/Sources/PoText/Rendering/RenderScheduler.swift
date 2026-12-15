import UIKit

/// Limits concurrent CPU work and the estimated RGBA backing stores being created.
/// Already-displayed bitmaps belong to their views, outside this transient budget.
actor RenderScheduler {
    static let shared = RenderScheduler()
    private let maxJobs = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
    private let budget = 24 * 1024 * 1024 // pixels
    private var active = 0
    private var pixels = 0
    private struct Pending {
        let id: UUID
        let pixels: Int
        let visible: Bool
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var queue = [Pending]()

    private func acquire(_ cost: Int, visible: Bool) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                let index = visible ? queue.firstIndex { !$0.visible } ?? queue.endIndex : queue.endIndex
                queue.insert(Pending(id: id, pixels: cost, visible: visible, continuation: continuation), at: index)
                drain()
            }
        } onCancel: {
            Task { await self.removePending(id) }
        }
    }

    private func removePending(_ id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: index).continuation.resume(returning: false)
        drain()
    }

    private func release(_ cost: Int) {
        active -= 1
        pixels -= cost
        drain()
    }

    private func drain() {
        while active < maxJobs, let first = queue.first, pixels + first.pixels <= budget {
            active += 1
            pixels += queue.removeFirst().pixels
            first.continuation.resume(returning: true)
        }
    }

    @concurrent
    nonisolated func perform<Result: Sendable>(size: CGSize = .zero, scale: CGFloat = 1,
                                               visible: Bool = false,
                                               _ work: @Sendable () -> Result) async throws -> Result {
        try Task.checkCancellation()
        let area = ceil(size.width * scale) * ceil(size.height * scale)
        let cost = area.isFinite ? Int(min(CGFloat(TextRenderer.maxPixels), max(0, area))) : 0
        guard await acquire(cost, visible: visible) else { throw CancellationError() }
        let result = Task.isCancelled ? nil : autoreleasepool(invoking: work)
        await release(cost)
        guard let result, !Task.isCancelled else { throw CancellationError() }
        return result
    }
}

extension PoText {
    /// Precompute a layout for this value on the shared worker queue.
    public func layout(width: CGFloat, lineLimit: Int? = nil, engine: TextLayoutEngine = .coreText,
                       environment: TextEnvironment = .init()) async throws -> TextLayout {
        try await layout(in: TextContainer(width: width, lineLimit: lineLimit), engine: engine, environment: environment)
    }

    public func layout(in container: TextContainer, engine: TextLayoutEngine = .coreText,
                       environment: TextEnvironment = .init()) async throws -> TextLayout {
        try await RenderScheduler.shared.perform {
            engine.layoutForWorker(self, in: container, environment: environment)
        }
    }

    public static func layout(_ text: PoText, width: CGFloat, lineLimit: Int? = nil,
                              engine: TextLayoutEngine = .coreText, environment: TextEnvironment = .init()) async throws -> TextLayout {
        try await text.layout(width: width, lineLimit: lineLimit, engine: engine, environment: environment)
    }

    public static func layout(_ text: PoText, in container: TextContainer,
                              engine: TextLayoutEngine = .coreText, environment: TextEnvironment = .init()) async throws -> TextLayout {
        try await text.layout(in: container, engine: engine, environment: environment)
    }
}

extension TextLayout {
    public func render() async throws -> UIImage? {
        let canvas = CGSize(width: container.width.isFinite ? container.width : size.width, height: size.height)
        return try await RenderScheduler.shared.perform(size: canvas, scale: environment.scale) {
            TextRenderer().image(self, size: canvas, origin: .zero)
        }
    }
}

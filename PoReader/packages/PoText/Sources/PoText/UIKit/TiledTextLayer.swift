import UIKit

/// Core Animation may draw several tiles concurrently. Each commit owns a new
/// layer so late callbacks cannot paint a newer snapshot with old content.
final class TiledTextLayer: CATiledLayer {
    private let snapshot: DisplaySnapshot

    init(snapshot: DisplaySnapshot) {
        self.snapshot = snapshot
        super.init()
        contentsScale = snapshot.layout.environment.scale
        tileSize = CGSize(width: 1024, height: 1024)
    }

    override init(layer: Any) {
        snapshot = (layer as! TiledTextLayer).snapshot
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    override class func fadeDuration() -> CFTimeInterval { 0 }

    override func draw(in context: CGContext) {
        guard case .tiled(let metrics) = snapshot.surface else { return }
        PoText.Renderer().draw(snapshot.layout, in: context, at: snapshot.origin, tile: metrics)
    }
}

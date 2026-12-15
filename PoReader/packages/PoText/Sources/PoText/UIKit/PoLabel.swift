import UIKit

@MainActor
public final class PoLabel: UIView {
    public struct ActionContext {
        public let label: PoLabel
        public let hit: PoText.Hit
        public let text: PoText
        public var selectedString: String { (text.string as NSString).substring(with: NSRange(hit.utf16Range)) }
    }

    /// The engine used for measurement and layout throughout this label's lifetime.
    public let engine: PoText.LayoutEngine

    /// Handles links without an explicit tap handler. No URL opens automatically.
    public var onOpenURL: (@MainActor (URL) -> Void)?

    /// The original content. Label defaults never overwrite explicit fragment styles.
    public var text: PoText {
        didSet {
            invalidate(geometry: !text.hasSameGeometry(as: oldValue))
        }
    }

    /// Fills missing attributes for both measurement and display, including after reuse.
    public var defaultStyle = PoText.Style() {
        didSet {
            guard defaultStyle != oldValue else { return }
            invalidate(geometry: defaultStyle.typography != oldValue.typography ||
                       defaultStyle.paragraph != oldValue.paragraph)
        }
    }

    public var configuration: PoText.Container.Configuration = .singleLine {
        didSet { invalidate(geometry: true) }
    }
    public var lineLimit: Int? {
        get { configuration.lineLimit }
        set { configuration.lineLimit = newValue }
    }
    public var verticalAlignment: PoText.VerticalAlignment = .center {
        didSet { invalidate(geometry: false) }
    }
    public var displaysAsynchronously = true {
        didSet { invalidate(geometry: false) }
    }
    public var clearsBeforeDisplay = false

    private(set) var displayRevision: UInt64 = 0
    var explicitAccessibility: Bool?
    var textElement: UIAccessibilityElement?

    public var displayedLayout: PoText.Layout? { snapshot?.layout }

    private let coordinator = RenderCoordinator()
    private let host = AttachmentHost()
    let interaction = InteractionController()
    private(set) var snapshot: DisplaySnapshot?
    private var cache = LabelLayoutCache()
    private var needsRender = true
    private var lastSize = CGSize.zero
    var trackingAction = false
    private let bitmap = CALayer()
    private var tiles: TiledTextLayer?

    public init(_ text: PoText = PoText(), engine: PoText.LayoutEngine = .coreText, frame: CGRect = .zero) {
        self.engine = engine
        self.text = text
        super.init(frame: frame)
        setup()
    }

    public convenience init(_ string: String, engine: PoText.LayoutEngine = .coreText) {
        self.init(PoText(string), engine: engine)
    }
    public convenience init(engine: PoText.LayoutEngine = .coreText, @PoTextBuilder _ content: () -> PoText) {
        self.init(content(), engine: engine)
    }

    public required init?(coder: NSCoder) {
        engine = .coreText
        text = PoText()
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        accessibilityTraits = .staticText
        layer.addSublayer(bitmap)
        clipsToBounds = true
        setNeedsLayout()
    }

    /// Adopt the content and constraints. Reuse geometry only when the engine,
    /// environment and available size are compatible with this label.
    public func display(_ layout: PoText.Layout) {
        text = layout.text
        configuration = layout.container.configuration
        cache.adopt(layout, engine: engine, defaults: defaultStyle, environment: .init(traits: traitCollection))
    }

    public func hitTestText(at point: CGPoint) -> PoText.Hit? { snapshot?.hitTest(point) }

    public override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = size.width > 0 && size.width.isFinite ? size.width : 1_000_000
        if let size = cache.measuredSize(for: width) { return size }
        let container = configuration.container(CGSize(width: width, height: CGFloat.infinity))
        let result = engine.measure(text, in: container, environment: .init(traits: traitCollection),
                                    defaults: defaultStyle)
        cache.measurement = (width, result)
        return result
    }

    public override var intrinsicContentSize: CGSize { sizeThatFits(bounds.size) }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let changed = previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory ||
            previousTraitCollection?.displayScale != traitCollection.displayScale ||
            previousTraitCollection?.legibilityWeight != traitCollection.legibilityWeight
        if changed || traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            invalidate(geometry: changed)
        }
    }

    private func invalidate(geometry: Bool) {
        coordinator.cancel()
        if geometry {
            cache = LabelLayoutCache()
            invalidateIntrinsicContentSize()
        }
        if text.runs.isEmpty || clearsBeforeDisplay { commit(nil) }
        needsRender = true
        setNeedsLayout()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard needsRender || lastSize != size else { return }
        if lastSize.width != size.width { invalidateIntrinsicContentSize() }
        if lastSize != size { commit(nil) }
        lastSize = size
        needsRender = false
        let environment = PoText.Environment(traits: traitCollection)
        let request = RenderRequest(engine: engine, text: text, defaults: defaultStyle,
                                    container: configuration.container(size), environment: environment,
                                    alignment: verticalAlignment, cached: cache.reusableLayout(for: size))
        coordinator.submit(request, async: displaysAsynchronously) { [weak self] result in
            guard let self, self.bounds.size == size else { return }
            self.cache.layout = result?.layout
            self.commit(result)
        }
    }

    private func commit(_ value: DisplaySnapshot?) {
        interaction.cancel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bitmap.frame = bounds
        tiles?.removeFromSuperlayer()
        tiles = nil
        bitmap.contentsScale = value?.image?.scale ?? 1
        bitmap.contents = value?.image?.cgImage
        if let value, case .tiled = value.surface {
            let tiled = TiledTextLayer(snapshot: value)
            tiled.frame = bounds
            layer.insertSublayer(tiled, above: bitmap)
            tiles = tiled
            tiled.setNeedsDisplay()
        }
        textElement = nil
        displayRevision &+= 1
        snapshot = value
        host.update(value, in: self)
        CATransaction.commit()
    }
}

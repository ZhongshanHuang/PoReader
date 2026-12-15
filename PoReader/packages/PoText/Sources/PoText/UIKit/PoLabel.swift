import UIKit

@MainActor
public final class PoLabel: UIView {
    public struct ActionContext {
        public let label: PoLabel
        public let hit: TextHit
        public let text: PoText
        public var selectedString: String { (text.string as NSString).substring(with: NSRange(hit.range)) }
    }

    public typealias Configuration = TextContainer.Configuration

    /// The engine used for measurement and layout throughout this label's lifetime.
    public let engine: TextLayoutEngine

    /// Handles links without an explicit tap handler. No URL opens automatically.
    public var onOpenURL: (@MainActor (URL) -> Void)?

    /// The original content. Label defaults never overwrite explicit fragment styles.
    public var text: PoText {
        didSet {
            styledText = nil
            invalidate(geometry: !text.hasSameGeometry(as: oldValue))
        }
    }

    /// Fills missing attributes for both measurement and display, including after reuse.
    public var defaultStyle = PoText.Style() {
        didSet {
            guard defaultStyle != oldValue else { return }
            styledText = nil
            invalidate(geometry: defaultStyle.typography != oldValue.typography ||
                       defaultStyle.paragraph != oldValue.paragraph)
        }
    }

    private var styledText: PoText?
    private var resolvedText: PoText {
        guard defaultStyle != .init() else { return text }
        if let styledText { return styledText }
        let value = text.updatingStyle { $0 = defaultStyle.overlay($0) }
        styledText = value
        return value
    }

    public var configuration = Configuration() {
        didSet { invalidate(geometry: true) }
    }
    public var lineLimit: Int? {
        get { configuration.lineLimit }
        set { configuration.lineLimit = newValue }
    }
    public var verticalAlignment: TextVerticalAlignment = .center {
        didSet { invalidate(geometry: false) }
    }
    public var displaysAsynchronously = true {
        didSet { invalidate(geometry: false) }
    }
    public var clearsBeforeDisplay = false

    private(set) var displayRevision: UInt64 = 0
    private var explicitAccessibility: Bool?
    private var textElement: UIAccessibilityElement?

    public override var isAccessibilityElement: Bool {
        get { explicitAccessibility ?? (subviews.isEmpty && displayedLayout?.lines.isEmpty == false) }
        set { explicitAccessibility = newValue }
    }

    public override var accessibilityElements: [Any]? {
        get {
            if let custom = super.accessibilityElements { return custom }
            guard !isAccessibilityElement, !subviews.isEmpty, displayedLayout != nil,
                  let title = accessibilityLabel, !title.isEmpty else { return nil }
            let textElement = self.textElement ?? UIAccessibilityElement(accessibilityContainer: self)
            self.textElement = textElement
            textElement.accessibilityLabel = title
            textElement.accessibilityFrameInContainerSpace = bounds
            textElement.accessibilityTraits = accessibilityTraits
            textElement.accessibilityCustomActions = accessibilityCustomActions
            return [textElement] + subviews
        }
        set { super.accessibilityElements = newValue }
    }

    public override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { super.accessibilityCustomActions ?? textActions() }
        set { super.accessibilityCustomActions = newValue }
    }

    public override var accessibilityLabel: String? {
        get { super.accessibilityLabel ?? displayedLayout?.displayedString.replacingOccurrences(of: "\u{fffc}", with: "") }
        set { super.accessibilityLabel = newValue }
    }

    public var displayedLayout: TextLayout? { snapshot?.layout }

    private let coordinator = RenderCoordinator()
    private let host = AttachmentHost()
    let interaction = InteractionController()
    private(set) var snapshot: DisplaySnapshot?
    private var cached: TextLayout?
    private var measurement: (width: CGFloat, size: CGSize)?
    private var needsRender = true
    private var lastSize = CGSize.zero
    private var trackingAction = false
    private let bitmap = CALayer()
    private var tiles: TiledTextLayer?

    public init(_ text: PoText = PoText(), engine: TextLayoutEngine = .coreText, frame: CGRect = .zero) {
        self.engine = engine
        self.text = text
        super.init(frame: frame)
        setup()
    }

    public convenience init(_ string: String, engine: TextLayoutEngine = .coreText) {
        self.init(PoText(string), engine: engine)
    }
    public convenience init(engine: TextLayoutEngine = .coreText, @PoTextBuilder _ content: () -> PoText) {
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
    public func display(_ layout: TextLayout) {
        text = layout.text
        let c = layout.container
        configuration = c.configuration
        if layout.engine == engine,
           defaultStyle == .init() || resolvedText.hasSameGeometry(as: layout.text),
           layout.environment.traits.preferredContentSizeCategory == traitCollection.preferredContentSizeCategory,
           layout.environment.traits.legibilityWeight == traitCollection.legibilityWeight,
           layout.environment.scale == TextEnvironment(traits: traitCollection).scale {
            cached = layout
        }
    }

    public func hitTestText(at point: CGPoint) -> TextHit? { snapshot?.hitTest(point) }

    public override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = size.width > 0 && size.width.isFinite ? size.width : 1_000_000
        if let measurement, measurement.width == width { return measurement.size }
        let result: CGSize
        if let cached, cached.container.width == width, !cached.isTruncated || cached.container.height.isInfinite {
            result = cached.size
        } else {
            let container = configuration.container(CGSize(width: width, height: CGFloat.infinity))
            result = engine.measure(resolvedText, in: container, environment: .init(traits: traitCollection))
        }
        measurement = (width, result)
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
            measurement = nil
            cached = nil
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
        let environment = TextEnvironment(traits: traitCollection)
        let content = resolvedText
        var reuse: TextLayout?
        if let cached, cached.container.width == size.width,
           cached.container.height == size.height ||
           (cached.size.height <= size.height && (cached.container.height.isInfinite || !cached.isTruncated)) {
            reuse = cached.restyled(content, environment: environment)
        }
        let request = RenderRequest(engine: engine, text: content, container: configuration.container(size),
                                    environment: environment, alignment: verticalAlignment, cached: reuse)
        coordinator.submit(request, async: displaysAsynchronously) { [weak self] result in
            guard let self, self.bounds.size == size else { return }
            self.cached = result?.layout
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

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let point = touches.first?.location(in: self) {
            trackingAction = interaction.begin(point, label: self, snapshot: snapshot)
        }
        if !trackingAction { super.touchesBegan(touches, with: event) }
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingAction else { super.touchesMoved(touches, with: event); return }
        if let point = touches.first?.location(in: self) { interaction.move(point) }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingAction else { super.touchesEnded(touches, with: event); return }
        trackingAction = false
        interaction.end()
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingAction else { super.touchesCancelled(touches, with: event); return }
        trackingAction = false
        interaction.cancel()
    }
}

extension PoLabel {
    @discardableResult public func lineLimit(_ count: Int?) -> Self { lineLimit = count; return self }
    @discardableResult public func alignment(_ value: NSTextAlignment) -> Self { defaultStyle.paragraph.alignment = value; return self }
    @discardableResult public func verticalAlignment(_ value: TextVerticalAlignment) -> Self { verticalAlignment = value; return self }
    @discardableResult public func font(_ value: PoText.Font) -> Self { defaultStyle.typography.font = value; return self }
    @discardableResult public func foregroundColor(_ value: UIColor) -> Self { defaultStyle.paint.foreground = value; return self }
    @discardableResult public func truncation(_ value: TextContainer.Truncation) -> Self {
        configuration.truncation = value
        return self
    }
}

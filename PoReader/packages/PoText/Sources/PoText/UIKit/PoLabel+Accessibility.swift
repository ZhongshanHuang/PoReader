import UIKit

extension PoLabel {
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

    /// Build VoiceOver actions only on demand, in logical reading order.
    func textActions() -> [UIAccessibilityCustomAction]? {
        guard let layout = displayedLayout else { return nil }
        let revision = displayRevision
        var actions = [UIAccessibilityCustomAction]()
        var visited = Set<PoText.Position>()
        for segment in layout.indexMap.segments {
            let origin = segment.start.origin
            let text = layout.content(origin)
            let end = segment.start.offset + segment.display.count
            var offset = segment.start.offset
            while offset < end {
                let hit = layout.hit(at: .init(origin: origin, offset: offset))
                defer { offset = hit.utf16Range.upperBound }
                guard let action = hit.action,
                      visited.insert(.init(origin: origin, offset: hit.utf16Range.lowerBound)).inserted else { continue }
                let visible = offset..<min(end, hit.utf16Range.upperBound)
                let title = (text.string as NSString).substring(with: NSRange(visible))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                if action.tap != nil || (action.link != nil && onOpenURL != nil) {
                    actions.append(UIAccessibilityCustomAction(name: title) { [weak self] _ in
                        guard let self, self.displayRevision == revision,
                              let text = self.displayedLayout?.content(origin) else { return false }
                        return ActionContext(label: self, hit: hit, text: text).activate()
                    })
                }
                if let handler = action.longPress {
                    actions.append(UIAccessibilityCustomAction(name: "Long press \(title)") { [weak self] _ in
                        guard let self, self.displayRevision == revision,
                              let text = self.displayedLayout?.content(origin) else { return false }
                        handler.perform(.init(label: self, hit: hit, text: text))
                        return true
                    })
                }
            }
        }
        return actions.isEmpty ? nil : actions
    }
}

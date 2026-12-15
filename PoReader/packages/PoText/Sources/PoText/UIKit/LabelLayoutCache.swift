import UIKit

/// A constrained layout can answer an unconstrained size query only when
/// the height did not hide content. Measurement never replaces a snapshot.
struct LabelLayoutCache {
    var layout: PoText.Layout?
    var measurement: (width: CGFloat, size: CGSize)?

    func measuredSize(for width: CGFloat) -> CGSize? {
        if let measurement, measurement.width == width { return measurement.size }
        guard let layout, layout.container.width == width,
              !layout.isTruncated || layout.container.height.isInfinite else { return nil }
        return layout.size
    }

    func reusableLayout(for size: CGSize) -> PoText.Layout? {
        guard let layout, layout.container.width == size.width,
              layout.container.height == size.height ||
              (layout.size.height <= size.height && (layout.container.height.isInfinite || !layout.isTruncated))
        else { return nil }
        return layout
    }

    mutating func adopt(_ value: PoText.Layout, engine: PoText.LayoutEngine,
                        defaults: PoText.Style, environment: PoText.Environment) {
        let previous = value.environment
        guard value.engine == engine, previous.scale == environment.scale,
              previous.traits.preferredContentSizeCategory == environment.traits.preferredContentSizeCategory,
              previous.traits.legibilityWeight == environment.traits.legibilityWeight else { return }
        if defaults.typography != .init() || defaults.paragraph != .init() {
            for run in value.text.runs {
                let resolved = defaults.overlay(run.style)
                guard resolved.typography == run.style.typography,
                      resolved.paragraph == run.style.paragraph else { return }
            }
        }
        layout = value
    }
}

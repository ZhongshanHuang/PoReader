import UIKit

extension PoText {
    public struct Action: Hashable, Sendable {
        public internal(set) var link: URL?
        var tap: Handler?
        var longPress: Handler?
        var highlight: UIColor?

        /// One modifier shares a handler across all of its styled runs.
        /// Separate modifiers keep independent hit ranges even for identical text.
        final class Handler: Hashable, Sendable {
            let perform: @MainActor (PoLabel.ActionContext) -> Void

            init(_ perform: @escaping @MainActor (PoLabel.ActionContext) -> Void) {
                self.perform = perform
            }

            static func == (lhs: Handler, rhs: Handler) -> Bool { lhs === rhs }
            func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
        }
    }

    /// Assigns a URL for the label's onOpenURL handler. An explicit tap takes precedence.
    public func link(_ url: URL) -> Self {
        updatingAction { $0.link = url }
    }

    /// Handles taps on this fragment. Use the context's label to avoid retaining the view.
    public func onTap(highlight: UIColor? = nil,
                      perform: @escaping @MainActor (PoLabel.ActionContext) -> Void) -> Self {
        let handler = Action.Handler(perform)
        return updatingAction {
            $0.tap = handler
            $0.highlight = highlight
        }
    }

    public func onTap(highlight: UIColor? = nil, perform: @escaping @MainActor () -> Void) -> Self {
        onTap(highlight: highlight) { _ in perform() }
    }

    /// A recognized long press consumes the tap.
    public func onLongPress(perform: @escaping @MainActor (PoLabel.ActionContext) -> Void) -> Self {
        let handler = Action.Handler(perform)
        return updatingAction { $0.longPress = handler }
    }

    public func onLongPress(perform: @escaping @MainActor () -> Void) -> Self {
        onLongPress { _ in perform() }
    }
}

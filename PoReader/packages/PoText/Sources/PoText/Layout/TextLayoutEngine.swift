import UIKit

/// Selects a line breaking and shaping implementation. The value is stateless
/// and can be shared between labels or concurrent layout requests.
public struct TextLayoutEngine: Hashable, Sendable {
    public static let coreText = Self(CoreTextTypesetter.self)
    public static let textKit1 = Self(TextKit1Typesetter.self)

    let backend: any LineTypesetter.Type

    public init() { self = .coreText }
    private init(_ backend: any LineTypesetter.Type) { self.backend = backend }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.backend == rhs.backend }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(backend)) }

    public func measure(_ text: PoText, in container: TextContainer,
                        environment: TextEnvironment = .init()) -> CGSize {
        make(text, container, environment, measuring: true).size
    }

    public func layout(_ text: PoText, in container: TextContainer,
                       environment: TextEnvironment = .init()) -> TextLayout {
        make(text, container, environment, measuring: false)
    }

    // A cancelled worker discards its partial layout. Public synchronous queries
    // always return a complete result, even when the caller task was cancelled.
    func layoutForWorker(_ text: PoText, in container: TextContainer, environment: TextEnvironment) -> TextLayout {
        make(text, container, environment, measuring: false, cancellable: true)
    }

    private func make(_ text: PoText, _ container: TextContainer,
                      _ environment: TextEnvironment, measuring: Bool, cancellable: Bool = false) -> TextLayout {
        LayoutBuilder(engine: self, container: container, cancellable: cancellable)
            .make(text, environment: environment, measuring: measuring)
    }
}

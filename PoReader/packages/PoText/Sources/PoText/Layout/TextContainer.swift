import UIKit

extension PoText {
    public struct Container: Sendable {
        public enum Truncation: Sendable {
            case head(PoText = PoText("…"))
            case middle(PoText = PoText("…"))
            case tail(PoText = PoText("…"))
            case clip

            var token: PoText {
                switch self {
                case .head(let t), .middle(let t), .tail(let t): t
                case .clip: PoText()
                }
            }
        }

        public struct Configuration: Sendable {
            public var lineLimit: Int?
            public var truncation: Container.Truncation
            public var insets: UIEdgeInsets
            /// Rectangles in container coordinates. Each row uses the widest free interval.
            public var exclusions: [CGRect]

            public static let singleLine = Self(lineLimit: 1)
            public static let unlimited = Self()

            public init(lineLimit: Int? = nil, truncation: Container.Truncation = .tail(),
                        insets: UIEdgeInsets = .zero, exclusions: [CGRect] = []) {
                self.lineLimit = lineLimit
                self.truncation = truncation
                self.insets = insets
                self.exclusions = exclusions
            }

            func container(_ size: CGSize) -> Container {
                Container(width: size.width, height: size.height, configuration: self)
            }
        }

        public var width: CGFloat
        public var height: CGFloat
        public var configuration: Configuration
        public var lineLimit: Int? {
            get { configuration.lineLimit }
            set { configuration.lineLimit = newValue }
        }
        public var truncation: Truncation {
            get { configuration.truncation }
            set { configuration.truncation = newValue }
        }
        public var insets: UIEdgeInsets {
            get { configuration.insets }
            set { configuration.insets = newValue }
        }
        public var exclusions: [CGRect] {
            get { configuration.exclusions }
            set { configuration.exclusions = newValue }
        }

        public init(width: CGFloat, height: CGFloat = .infinity, configuration: Configuration) {
            self.width = width
            self.height = height
            self.configuration = configuration
        }

        public init(width: CGFloat, height: CGFloat = .infinity, lineLimit: Int? = nil,
                    truncation: Truncation = .tail(), insets: UIEdgeInsets = .zero, exclusions: [CGRect] = []) {
            self.init(width: width, height: height, configuration: .init(
                lineLimit: lineLimit, truncation: truncation, insets: insets, exclusions: exclusions))
        }
    }
}

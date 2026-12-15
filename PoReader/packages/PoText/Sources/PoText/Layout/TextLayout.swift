import UIKit

/// Locations are relative to the line origin and use a positive-up baseline.
/// One logical fragment may require several fallback fonts.
struct GlyphBatch: Sendable {
    let font: UIFont
    let glyphs: [CGGlyph]
    let positions: [CGPoint]
}

struct GlyphFragment: Sendable {
    let font: UIFont
    let batches: [GlyphBatch]
    let range: Range<Int>
    let rect: CGRect
    let clusters: [Cluster]

    struct Cluster: Sendable {
        let range: Range<Int>
        let rect: CGRect
    }
}

extension PoText {
    public struct Environment: Sendable {
        public let traits: UITraitCollection
        public let scale: CGFloat

        public init(traits: UITraitCollection = .current, scale: CGFloat? = nil) {
            self.traits = traits
            let value = scale ?? traits.displayScale
            self.scale = value.isFinite && value > 0 ? value : 1
        }
    }

    public struct Position: Hashable, Sendable {
        public enum Origin: Hashable, Sendable { case source, token }
        public let origin: Origin
        public let offset: Int
    }

    public struct IndexMap: Sendable {
        public struct Segment: Sendable {
            public let display: Range<Int>
            public let start: Position
        }
        public let segments: [Segment]

        public subscript(offset: Int) -> Position? {
            guard let segment = segments.first(where: { $0.display.contains(offset) }) else { return nil }
            return .init(origin: segment.start.origin,
                         offset: segment.start.offset + offset - segment.display.lowerBound)
        }
    }

    public struct Line: Sendable {
        public let rect: CGRect
        public let baseline: CGFloat
        public let displayRange: Range<Int>
        let fragments: [GlyphFragment]
    }

    public struct AttachmentPlacement: Sendable {
        public let attachment: PoText.Attachment
        public let position: Position
        public let rect: CGRect
    }

    public struct Hit: Sendable {
        public let position: Position
        public let action: PoText.Action?
        /// Full logical action range in the source or token, including hidden characters.
        public let utf16Range: Range<Int>
    }

    public struct Layout: Sendable {
        public let engine: LayoutEngine
        public let text: PoText
        public let container: Container
        public let environment: Environment
        public let size: CGSize
        public let lines: [Line]
        public let indexMap: IndexMap
        public let isTruncated: Bool
        let token: PoText

        func content(_ origin: Position.Origin) -> PoText { origin == .source ? text : token }

        func run(at offset: Int) -> PoText.Run? {
            guard let position = indexMap[offset] else { return nil }
            let value = content(position.origin)
            guard position.offset < value.utf16Count else { return nil }
            return value.runs[value.runIndex(at: position.offset)]
        }

        public var displayedString: String {
            indexMap.segments.map { segment in
                let value = content(segment.start.origin).string as NSString
                return value.substring(with: NSRange(location: segment.start.offset, length: segment.display.count))
            }.joined()
        }

        public var attachments: [AttachmentPlacement] {
            lines.flatMap { line in
                line.fragments.compactMap { fragment -> AttachmentPlacement? in
                    guard let pos = indexMap[fragment.range.lowerBound],
                          let attachment = run(at: fragment.range.lowerBound)?.attachment else { return nil }
                    return AttachmentPlacement(attachment: attachment, position: pos, rect: fragment.rect)
                }
            }
        }

        func firstLine(endingAfter y: CGFloat) -> Int {
            var low = 0, high = lines.count
            while low < high {
                let mid = (low + high) / 2
                if lines[mid].rect.maxY <= y { low = mid + 1 } else { high = mid }
            }
            return low
        }

        public func hitTest(_ point: CGPoint) -> Hit? {
            guard point.x >= 0, point.x < container.width, point.y >= 0, point.y < container.height else { return nil }
            let low = firstLine(endingAfter: point.y)
            guard low < lines.count, lines[low].rect.minY <= point.y else { return nil }
            let line = lines[low]
            for fragment in line.fragments where fragment.rect.contains(point) {
                guard let cluster = fragment.clusters.first(where: { $0.rect.contains(point) }),
                      let position = indexMap[cluster.range.lowerBound] else { continue }
                return hit(at: position)
            }
            return nil
        }

        func hit(at position: Position) -> Hit {
            let value = content(position.origin)
            let index = value.runIndex(at: position.offset)
            let run = value.runs[index]
            var start = index, end = index
            if let action = run.action {
                while start > 0, value.runs[start - 1].action == action { start -= 1 }
                while end + 1 < value.runs.count, value.runs[end + 1].action == action { end += 1 }
            }
            return Hit(position: position, action: run.action,
                           utf16Range: value.runs[start].utf16Range.lowerBound..<value.runs[end].utf16Range.upperBound)
        }

        /// Use indices from the original text's string.
        public func rects(for range: Range<String.Index>) -> [CGRect] {
            let offsets = NSRange(range, in: text.string)
            return rects(forUTF16Range: offsets.location..<offsets.upperBound)
        }

        /// UTF-16 offsets relative to the original text or truncation token.
        /// Returns only visible clusters. Middle truncation can yield disjoint rects.
        public func rects(forUTF16Range range: Range<Int>, in origin: Position.Origin = .source) -> [CGRect] {
            guard !range.isEmpty else { return [] }
            let visible = indexMap.segments.compactMap { segment -> Range<Int>? in
                guard segment.start.origin == origin else { return nil }
                let base = segment.start.offset
                let overlap = range.clamped(to: base..<(base + segment.display.count))
                guard !overlap.isEmpty else { return nil }
                let start = segment.display.lowerBound + (overlap.lowerBound - base)
                return start..<(start + overlap.count)
            }
            guard !visible.isEmpty else { return [] }
            var result = [CGRect]()
            for line in lines where visible.contains(where: { $0.overlaps(line.displayRange) }) {
                var current = CGRect.null
                for fragment in line.fragments {
                    for cluster in fragment.clusters {
                        guard visible.contains(where: { $0.overlaps(cluster.range) }) else { continue }
                        if !current.isNull && cluster.rect.minX > current.maxX + 0.01 {
                            result.append(current)
                            current = .null
                        }
                        current = current.union(cluster.rect)
                    }
                }
                if !current.isNull { result.append(current) }
            }
            return result
        }

        /// Reuse glyphs only with identical shaping inputs and run boundaries.
        func restyled(_ value: PoText, environment: Environment) -> Layout {
            var newToken = token
            if let start = lines.last?.displayRange.lowerBound, !token.runs.isEmpty {
                let base = value.runs[value.runIndex(at: start)].style
                newToken = container.truncation.token.firstLineToken(inheriting: base)
            }
            return Layout(engine: engine, text: value, container: container, environment: environment, size: size,
                              lines: lines, indexMap: indexMap, isTruncated: isTruncated, token: newToken)
        }
    }
}

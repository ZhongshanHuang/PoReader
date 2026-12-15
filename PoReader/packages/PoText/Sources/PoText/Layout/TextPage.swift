import UIKit

extension PoText {
    /// One source range and its occupied size, without glyph or bitmap storage.
    public struct Page: Sendable {
        /// UTF-16 offsets in the original text.
        public let utf16Range: Range<Int>
        public let size: CGSize
        /// A single forced line for which the viewport must be enlarged or the content scaled.
        public let isOversized: Bool
    }

    /// Streams rectangular pages. Use the same engine for pagination and display.
    /// Return false from the callback to stop at a page boundary.
    /// A line wider or taller than a page gets its own page to guarantee progress.
    @discardableResult
    public func enumeratePages(in size: CGSize, engine: LayoutEngine = .coreText,
                               environment: Environment = .init(),
                               _ body: (Page) -> Bool) -> Bool {
        guard utf16Count > 0, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return true
        }
        let backend = engine.backend
        let input = TypesettingInput(self, environment: environment, backend: backend)
        let container = Container(width: size.width, height: size.height)
        let prefix = backend.prefixLength(for: input, in: container)
        // Early termination often needs only the first page. On continued reading
        // switch once to the full typesetter, retaining paragraph and source offsets.
        var available = prefix ?? utf16Count
        var typesetter = backend.init(source: input.attributedString(in: 0..<available), lineLimit: nil)
        var cursor = LineCursor(input)
        var start = 0
        var width: CGFloat = 0, bottom: CGFloat = 0
        func emit(oversized: Bool = false) -> Bool {
            let scale = environment.scale
            let used = CGSize(width: ceil(width * scale) / scale, height: ceil(bottom * scale) / scale)
            let page = Page(utf16Range: start..<cursor.offset, size: used, isOversized: oversized)
            start = cursor.offset
            bottom = 0
            width = 0
            return body(page)
        }

        while cursor.offset < utf16Count {
            let line = cursor.line(using: typesetter, width: size.width)
            if cursor.needsFullInput(line, length: available) {
                available = utf16Count
                typesetter = backend.init(source: input.attributedString(), lineLimit: nil)
                continue
            }
            guard line.length > 0 else { return false }
            let height = line.height(for: cursor.paragraph)
            let oversized = line.exceeds(width: size.width) || height > size.height + 0.001
            if cursor.offset > start, oversized || bottom + cursor.spacing + height > size.height + 0.001 {
                guard emit() else { return false }
            }
            bottom += (cursor.offset == start ? 0 : cursor.spacing) + height
            cursor.advance(line)
            // Only Core Text stretches justified rows to the target width.
            width = max(width, line.width)
            if cursor.shouldJustify && engine == .coreText { width = max(width, size.width) }
            if oversized, !emit(oversized: true) { return false }
        }
        return start == cursor.offset || emit()
    }
}

import UIKit

/// One source range and its occupied size, without glyph or bitmap storage.
public struct TextPage: Sendable {
    /// UTF-16 offsets in the original text.
    public let range: Range<Int>
    public let size: CGSize
}

extension PoText {
    /// Streams rectangular Core Text pages. Return false to stop at a page boundary.
    /// An oversized first line is emitted alone so even a tiny page makes progress.
    @discardableResult
    public func enumeratePages(in size: CGSize, environment: TextEnvironment = .init(),
                               _ body: (TextPage) -> Bool) -> Bool {
        guard length > 0, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return true
        }
        let source = typesettingString(environment, using: CoreTextTypesetter.self)
        let typesetter = CoreTextTypesetter(source: source, lineLimit: nil)
        let string = source.string as NSString
        let newlines = CharacterSet.newlines as NSCharacterSet
        var start = 0, cursor = 0
        var width: CGFloat = 0, bottom: CGFloat = 0, spacing: CGFloat = 0
        var paragraph = runs[0].style.paragraph
        func emit() -> Bool {
            let scale = environment.scale
            let used = CGSize(width: ceil(width * scale) / scale, height: ceil(bottom * scale) / scale)
            return body(TextPage(range: start..<cursor, size: used))
        }

        while cursor < length {
            let line = typesetter.line(at: cursor, width: size.width, byCharacter: paragraph.wrapsByCharacter == true)
            let height = line.height(for: paragraph)
            if cursor > start, bottom + spacing + height > size.height + 0.001 {
                guard emit() else { return false }
                start = cursor
                bottom = 0
                spacing = 0
                width = 0
            }
            bottom += spacing + height
            cursor += line.length
            let ended = newlines.characterIsMember(string.character(at: cursor - 1))
            let justified = paragraph.alignment == .justified && !ended && cursor < length
            width = max(width, justified ? size.width : line.width)
            spacing = paragraph.spacing(afterParagraph: ended)
            if ended && cursor < length { paragraph = runs[runIndex(at: cursor)].style.paragraph }
        }
        return emit()
    }
}

import UIKit

/// The same paragraph state drives measurement, layout and pagination.
/// A candidate can be reshaped for exclusions before it is consumed.
struct LineCursor {
    private let input: TypesettingInput
    private(set) var offset = 0
    private(set) var paragraph: PoText.ParagraphStyle
    private(set) var spacing: CGFloat = 0
    private(set) var shouldJustify = false

    init(_ input: TypesettingInput) {
        self.input = input
        paragraph = input.text.utf16Count > 0 ? input.style(at: 0).paragraph : .init()
    }

    func line(using typesetter: any LineTypesetter, width: CGFloat) -> any ShapedLine {
        typesetter.line(at: offset, width: width, byCharacter: paragraph.wrapsByCharacter == true)
    }

    func needsFullInput(_ line: any ShapedLine, length: Int) -> Bool {
        length < input.text.utf16Count && (line.length == 0 || offset + 2 * line.length >= length)
    }

    mutating func advance(_ line: any ShapedLine) {
        offset += line.length
        let ended = (CharacterSet.newlines as NSCharacterSet).characterIsMember(input.string.character(at: offset - 1))
        shouldJustify = paragraph.alignment == .justified && !ended && offset < input.text.utf16Count
        spacing = paragraph.spacing(afterParagraph: ended)
        if ended && offset < input.text.utf16Count { paragraph = input.style(at: offset).paragraph }
    }
}

extension ShapedLine {
    func exceeds(width limit: CGFloat) -> Bool { width > limit + 0.001 }
}

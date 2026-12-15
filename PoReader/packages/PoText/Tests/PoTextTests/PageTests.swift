import UIKit
import Testing
@testable import PoText

@Suite struct PageTests {
    func article(_ string: String) -> PoText {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        style.lineSpacing = 7
        style.paragraphSpacing = 10
        style.alignment = .justified
        return PoText(NSAttributedString(string: string, attributes: [
            .font: UIFont(name: "PingFangSC-Regular", size: 18)!, .paragraphStyle: style]))
    }

    @Test func pageRoundTrip() throws {
        for sample in ["第一章\r\n换行\n空白\n\n结尾", "👩🏽‍💻👨‍👩‍👧‍👦🇨🇳👍🏽 e\u{301} o\u{308} क्‍ष العربية עברית\n", "中英文 mixed office ffi 12345，。！？\n"] {
            let text = article(String(repeating: sample, count: 8))
            let size = CGSize(width: 110, height: 95)
            var pages: [PoText.Page] = []
            text.enumeratePages(in: size) { pages.append($0); return true }
            var cursor = 0
            for page in pages {
                #expect(page.utf16Range.lowerBound == cursor)
                let range = try #require(Range(NSRange(page.utf16Range), in: text.string))
                let content = String(text.string[range])
                let layout = PoText.LayoutEngine.coreText.layout(article(content), in: .init(width: size.width, height: size.height, truncation: .clip))
                #expect(layout.displayedString == content)
                #expect(layout.size.height <= page.size.height + 0.001)
                cursor = page.utf16Range.upperBound
            }
            #expect(cursor == text.utf16Count)
        }
        let lines = PoText.LayoutEngine.coreText.layout(article("甲\n乙\r\n丙"), in: .init(width: 350))
        #expect(lines.lines.count == 3)
    }

    @Test func stopsAtFirstPage() {
        let text = article(String(repeating: "12345", count: 500))
        var count = 0
        let finished = text.enumeratePages(in: .init(width: 150, height: 70)) { _ in count += 1; return false }
        #expect(!finished)
        #expect(count == 1)
    }

    @Test func characterWrapAndParagraphBoundaries() {
        let text = article("a bbbbbbbbbbbbbbbb\r\n下一段")
        let layout = PoText.LayoutEngine.coreText.layout(text, in: .init(width: 70))
        #expect((layout.lines.first?.displayRange.count ?? 0) > 2)
        #expect(layout.displayedString == text.string)
        #expect(PoText(text.nsAttributedString).runs.first?.style.paragraph.wrapsByCharacter == true)
        let tiny = article("甲\r\n乙👩🏽‍💻")
        var chunks = [String]()
        tiny.enumeratePages(in: CGSize(width: 1, height: 1)) { page in
            chunks.append((tiny.string as NSString).substring(with: NSRange(page.utf16Range)))
            return true
        }
        #expect(chunks.joined() == tiny.string)
        #expect(!chunks.contains("\n"))
    }
}

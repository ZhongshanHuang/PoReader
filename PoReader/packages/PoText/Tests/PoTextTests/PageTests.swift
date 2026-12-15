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

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func pageRoundTrip(_ engine: PoText.LayoutEngine) throws {
        for sample in ["第一章\r\n换行\n空白\n\n结尾", "👩🏽‍💻👨‍👩‍👧‍👦🇨🇳👍🏽 e\u{301} o\u{308} क्‍ष العربية עברית\n", "中英文 mixed office ffi 12345，。！？\n"] {
            let text = article(String(repeating: sample, count: 8))
            let size = CGSize(width: 110, height: 95)
            var pages: [PoText.Page] = []
            let completed = text.enumeratePages(in: size, engine: engine) { pages.append($0); return true }
            #expect(completed)
            var cursor = 0
            for page in pages {
                #expect(page.utf16Range.lowerBound == cursor)
                let range = try #require(Range(NSRange(page.utf16Range), in: text.string))
                let content = String(text.string[range])
                let layout = engine.layout(article(content), in: .init(width: size.width, height: size.height, truncation: .clip))
                #expect(layout.displayedString == content)
                #expect(layout.size.height <= page.size.height + 0.001)
                cursor = page.utf16Range.upperBound
            }
            #expect(cursor == text.utf16Count)
        }
        let lines = engine.layout(article("甲\n乙\r\n丙"), in: .init(width: 350))
        #expect(lines.lines.count == 3)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func firstPageMatchesSelectedEngine(_ engine: PoText.LayoutEngine) throws {
        let text = article(String(repeating: "山川异域，风月同天。", count: 200))
        let environment = PoText.Environment(scale: 3)
        let size = CGSize(width: 137, height: 110)
        let box = PoText.Container(width: size.width, height: size.height, truncation: .clip)
        let layout = engine.layout(text, in: box, environment: environment)
        var first: PoText.Page?
        text.enumeratePages(in: size, engine: engine, environment: environment) {
            first = $0
            return false
        }
        let page = try #require(first)
        #expect(page.utf16Range == 0..<layout.displayedString.utf16.count)
        #expect(page.size.height == layout.size.height)
        if engine == .coreText {
            // The paginator uses the justification target without creating adjusted CTLines.
            #expect(page.size.width == size.width)
            text.enumeratePages(in: size, environment: environment) {
                #expect($0.utf16Range == page.utf16Range)
                #expect($0.size == page.size)
                return false
            }
        } else {
            #expect(page.size.width == layout.size.width)
        }
    }

    @Test func textKitContinuesPastMillionPointHeight() {
        let tall = PoText.attachment(size: CGSize(width: 75, height: 10_000)) { UIView() }
        var text = PoText()
        for _ in 0..<105 { text.append(tall) }
        var count = 0
        let completed = text.enumeratePages(in: CGSize(width: 80, height: 200), engine: .textKit1) { page in
            #expect(page.utf16Range == count..<(count + 1))
            #expect(page.isOversized)
            count += 1
            return true
        }
        #expect(completed)
        #expect(count == text.utf16Count)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func stopsAtFirstPage(_ engine: PoText.LayoutEngine) {
        let text = article(String(repeating: "12345", count: 500))
        var count = 0
        let finished = text.enumeratePages(in: .init(width: 150, height: 70), engine: engine) { _ in count += 1; return false }
        #expect(!finished)
        #expect(count == 1)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func characterWrapAndParagraphBoundaries(_ engine: PoText.LayoutEngine) {
        let text = article("a bbbbbbbbbbbbbbbb\r\n下一段")
        let layout = engine.layout(text, in: .init(width: 70))
        #expect((layout.lines.first?.displayRange.count ?? 0) > 2)
        #expect(layout.displayedString == text.string)
        #expect(PoText(text.nsAttributedString).runs.first?.style.paragraph.wrapsByCharacter == true)
        let tiny = article("甲\r\n乙👩🏽‍💻")
        var chunks = [String]()
        tiny.enumeratePages(in: CGSize(width: 1, height: 1), engine: engine) { page in
            chunks.append((tiny.string as NSString).substring(with: NSRange(page.utf16Range)))
            return true
        }
        #expect(chunks.joined() == tiny.string)
        #expect(!chunks.contains("\n"))
    }
}

import Testing
import UIKit
import PoText
import class TextKitReference.TextLayout
import struct TextKitReference.TextContainer

@Suite struct ComparisonTests {
    @Test(arguments: ["Hello", "中文排版", "e\u{301} 🇨🇳", "مرحبا", "mixed 中 ABC"],
          [PoText.LayoutEngine.coreText, .textKit1])
    func singleLineGeometry(_ string: String, engine: PoText.LayoutEngine) {
        let source = NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: 17)])
        let size = CGSize(width: 320, height: 100)
        let old = TextKitReference.TextLayout(attributedString: source, container: .init(size: size))
        let new = engine.layout(PoText(source), in: .init(width: size.width, height: size.height))
        #expect(new.engine == engine)
        #expect(new.lines.count == old.numberOfLines)
        #expect(new.displayedString == old.attributedString.string)
        #expect(abs(new.size.width - old.textBoundingSize.width) <= 2)
        #expect(abs(new.size.height - old.textBoundingSize.height) <= 3)
    }

    #if POTEXT_COMPARE_LAYOUT
    @Test func compareEngines() {
        let paragraph = "PoText lays out attributed text with UIKit, truncation, borders, highlights, and attachments. "
        for middle in [false, true] {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            let value = NSAttributedString(string: String(repeating: paragraph, count: middle ? 80 : 260),
                                           attributes: [.font: UIFont.systemFont(ofSize: 17), .paragraphStyle: style])
            let text = PoText(value)
            let size = CGSize(width: middle ? 180 : 220, height: middle ? 28 : 2000)
            var old = TextKitReference.TextContainer(size: size)
            old.maximumNumberOfLines = middle ? 1 : 0
            old.lineBreakMode = middle ? .byTruncatingMiddle : .byTruncatingTail
            func median(_ work: () -> Int) -> Double {
                var samples = [Double]()
                for _ in 0..<11 {
                    let start = CFAbsoluteTimeGetCurrent()
                    let count = autoreleasepool(invoking: work)
                    samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                    #expect(count > 0)
                }
                return samples.sorted()[5]
            }
            let baseline = median { TextKitReference.TextLayout(attributedString: value, container: old).numberOfLines }
            func time(_ engine: PoText.LayoutEngine) -> Double {
                median {
                    engine.layout(text, in: .init(width: size.width, height: size.height,
                                                   lineLimit: middle ? 1 : nil,
                                                   truncation: middle ? .middle() : .tail())).lines.count
                }
            }
            print("Layout median (ms), middle=\(middle), reference=\(baseline), CoreText=\(time(.coreText)), TextKit1=\(time(.textKit1))")
        }
    }
    #endif
}

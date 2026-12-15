import Testing
import UIKit
@testable import PoText

@Suite(.serialized)
@MainActor
struct ArchitectureTests {
    private let engine = PoText.LayoutEngine.coreText
    private let environment = PoText.Environment(scale: 2)

    @Test func containerDefaults() {
        let text = PoText("First\nSecond")
        let implicit = engine.layout(text, in: .init(width: 200))
        let explicit = engine.layout(text, in: .init(width: 200, configuration: .init()))
        let label = PoLabel().lineLimit(1)
        label.display(implicit)
        #expect(implicit.displayedString == text.string)
        #expect(explicit.displayedString == implicit.displayedString)
        #expect(label.lineLimit == nil)
        #expect(PoLabel().lineLimit == 1)
        #expect(PoText.Container.Configuration.singleLine.lineLimit == 1)
        #expect(PoText.Container.Configuration.unlimited.lineLimit == nil)
        #expect(text.sizeThatFits(width: 200) == implicit.size)
        #expect(PoText("👨‍👩‍👧‍👦").utf16Count == 11)
        label.font = .headline
        label.textColor = .red
        label.textAlignment = .right
        #expect(label.defaultStyle == .headline.foregroundColor(.red).alignment(.right))
        label.font = nil
        label.textColor = nil
        #expect(label.defaultStyle == PoText.Style().alignment(.right))
    }

    @Test func indirectPaintKeepsValueSemantics() {
        let border = PoText.Border(fillColor: .red, cornerRadius: 3)
        let original = PoText.Style.body.textBorder(border).textBlockBorder(border)
            .shadow(.init(color: .blue, blur: 3))
        var copy = original
        copy.paint.border?.cornerRadius = 8
        copy.paint.shadow = nil
        #expect(original.paint.border?.cornerRadius == 3)
        #expect(copy.paint.blockBorder?.cornerRadius == 3)
        #expect(original.paint.shadow != nil)
        #expect(Set([original, copy]).count == 2)
        copy.paint.border = border
        copy.paint.shadow = original.paint.shadow
        #expect(Set([original, copy]).count == 1)
        let text = PoText("Read", style: original)
        #expect(PoText(text.nsAttributedString).runs == text.runs)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func oversizedAttachment(_ engine: PoText.LayoutEngine) {
        let pageSize = CGSize(width: 80, height: 180)
        let text = PoText {
            "abc\n"
            PoText.attachment(size: CGSize(width: 120, height: 30)) { UIView() }
            "xyz"
        }
        var pages = [PoText.Page]()
        text.enumeratePages(in: pageSize, engine: engine, environment: environment) { page in
            pages.append(page)
            return true
        }
        #expect(pages.map(\.utf16Range) == [0..<4, 4..<5, 5..<8])
        #expect(pages.map(\.isOversized) == [false, true, false])
        #expect(pages.first(where: \.isOversized)?.size.width == 120)
        var callbacks = 0
        let completed = text.enumeratePages(in: pageSize, engine: engine) { page in
            callbacks += 1
            return !page.isOversized
        }
        #expect(!completed)
        #expect(callbacks == 2)
    }

    @Test func underlineVariants() async throws {
        let text = PoText("Review this underline").foregroundColor(.black)
        func png(_ style: NSUnderlineStyle) async throws -> Data {
            let layout = engine.layout(text.underline(style), in: .init(width: 250), environment: environment)
            let image = try await layout.render()
            return try #require(image?.pngData())
        }
        let plain = try await png(.single)
        let dashed = try await png([.single, .patternDash])
        let words = try await png([.single, .byWord])
        #expect(dashed != plain)
        #expect(words != plain)
        #expect(dashed != words)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func replayReaderPages(_ engine: PoText.LayoutEngine) throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 7
        paragraph.paragraphSpacing = 10
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.alignment = .justified
        let font = try #require(UIFont(name: "PingFangSC-Regular", size: 18))
        let template = NSAttributedString(string: "X", attributes: [.font: font, .paragraphStyle: paragraph])
        let style = try #require(PoText(template).runs.first?.style)
        let samples = [
            "第一章 大风起兮云飞扬，安得猛士兮守四方？「你好」\r\n下一段。“测，试。”",
            "Hello  world! 一个例子。swift example test…Hi!😃👩🏽‍💻🏳️‍🌈 e\u{301} café مرحبا",
            "一二三四五六七八九十",
            "最简单的分页，不带任何字体变化，数据应当完整可见。"
        ]
        var pageCount = 0
        for sample in samples {
            let text = PoText(String(repeating: sample, count: 80), style: style)
            for width: CGFloat in [80, 140, 200, 320, 350, 353, 362, 375, 390, 400] {
                let size = CGSize(width: width, height: 345)
                let box = PoText.Container(width: width, height: size.height, truncation: .clip)
                var cursor = 0
                text.enumeratePages(in: size, engine: engine, environment: environment) { page in
                    #expect(cursor == page.utf16Range.lowerBound)
                    #expect(!page.utf16Range.isEmpty)
                    let content = (text.string as NSString).substring(with: NSRange(page.utf16Range))
                    let replay = engine.layout(PoText(content, style: style), in: box, environment: environment)
                    #expect(!replay.isTruncated)
                    #expect(replay.displayedString.utf16.elementsEqual(content.utf16))
                    pageCount += 1
                    cursor = page.utf16Range.upperBound
                    return true
                }
                #expect(cursor == text.utf16Count)
            }
        }
        print("Replayed pages", pageCount)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func multilineTokenAndRestyle(_ engine: PoText.LayoutEngine) throws {
        let token = PoText { PoText("…more").onTap {}; "\r\nhidden" }
        let label = PoLabel(String(repeating: "a b ", count: 80), engine: engine).truncation(.tail(token))
        label.frame = CGRect(x: 0, y: 0, width: 150, height: 70)
        label.displaysAsynchronously = false
        for color in [UIColor.red, .blue] {
            label.textColor = color
            label.layoutIfNeeded()
            let layout = try #require(label.displayedLayout)
            #expect(layout.displayedString.hasSuffix("…more"))
            #expect(layout.token.string == "…more")
            #expect(layout.token.runs.first?.style.paint.foreground == color)
            let rect = try #require(layout.rects(forUTF16Range: 0..<5, in: .token).first)
            let hit = try #require(layout.hitTest(CGPoint(x: rect.midX, y: rect.midY)))
            #expect(hit.position.origin == .token)
            #expect(hit.utf16Range == 0..<5)
        }
    }

    @Test func shadowBlendMode() async throws {
        func render(_ mode: CGBlendMode) async throws -> Data {
            let text = PoText("Shadow test").foregroundColor(.red).backgroundColor(.yellow)
                .shadow(.init(color: .blue, offset: .init(width: 5, height: 0), blur: 1, blendMode: mode))
            let layout = engine.layout(text, in: .init(width: 180), environment: environment)
            let image = try await layout.render()
            return try #require(image?.pngData())
        }
        let normal = try await render(.normal)
        let multiply = try await render(.multiply)
        #expect(normal != multiply)
    }

    #if POTEXT_COMPARE_LAYOUT
    private func medianMS(_ body: () -> Int) -> Double {
        var samples = [Double]()
        for _ in 0..<9 {
            let start = CFAbsoluteTimeGetCurrent()
            let number = autoreleasepool(invoking: body)
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            #expect(number > 0)
        }
        return samples.sorted()[4]
    }

    @Test func runDensity() {
        print("Stride in bytes", MemoryLayout<PoText.Run>.stride, MemoryLayout<PoText.Style>.stride,
              MemoryLayout<PoText.Paint>.stride)
        let box = PoText.Container(width: 220, lineLimit: 1)
        for count in [1, 128, 1024, 4096] {
            var text = PoText()
            let part = String(repeating: "Aa ", count: 4096 / count)
            for index in 0..<count {
                text.append(PoText(part).foregroundColor(index.isMultiple(of: 2) ? .blue : .red))
            }
            #expect(text.utf16Count == 12288)
            #expect(text.runs.count == count)
            let bridge = medianMS { text.typesettingString(environment, using: CoreTextTypesetter.self).length }
            let measure = medianMS { Int(engine.measure(text, in: box, environment: environment).width) }
            let layout = medianMS { engine.layout(text, in: box, environment: environment).lines.count }
            let firstPage = medianMS {
                var length = 0
                text.enumeratePages(in: CGSize(width: 220, height: 300), environment: environment) { page in
                    length = page.utf16Range.count
                    return false
                }
                return length
            }
            print("Runs", count, "ms, bridge", bridge, "measure", measure, "layout", layout, "first page", firstPage)
            if count == 4096 {
                let label = PoLabel()
                for useDefault in [false, true] {
                    if useDefault { label.defaultStyle = .body }
                    let time = medianMS {
                        label.text = PoText()
                        label.text = text
                        return Int(label.sizeThatFits(CGSize(width: 220, height: 50)).width)
                    }
                    print("Clear, assign and sizeThatFits, .body", useDefault, "ms", time)
                }
            }
        }
    }
    #endif
}

import Testing
import UIKit
@testable import PoText

@Suite struct LayoutTests {

    @Test func builderPreservesLocalValuesAndOnlyMergesCompatibleRuns() {
        let base = PoText("A").foregroundColor(.red).onTap {}
        let optional: String? = nil
        let text = PoText(style: .init(font: .bold(size: 22), color: .blue)) {
            base
            optional
            for _ in 0..<2 { "B" }
            if true { "👩🏽‍💻" }
        }
        #expect(text.string == "ABB👩🏽‍💻")
        #expect(text.runs.count == 2)
        #expect(text.utf16Count == text.string.utf16.count)
        #expect(text.runs[0].style.paint.foreground == .red)
        #expect(text.runs[1].style.paint.foreground == .blue)
        #expect(text.runs[1].action == nil)
        #expect(base.runs[0].style.typography.font == nil)
    }

    @Test func bridgeCopiesParagraphAndIgnoresUnknownReferences() {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 8
        let source = NSMutableAttributedString(string: "Hello", attributes: [
            .paragraphStyle: p, .init("unsafe"): NSMutableString(string: "mutable"), .kern: 2.0
        ])
        let value = PoText(source)
        p.lineSpacing = 24
        source.mutableString.setString("World")
        #expect(value.string == "Hello")
        #expect(value.runs.first?.style.paragraph.lineSpacing == 8)
        #expect(value.runs.first?.style.typography.kern == 2)
        #expect(value.nsAttributedString.attribute(.init("unsafe"), at: 0, effectiveRange: nil) == nil)
        let url = URL(string: "https://example.com/read")!
        let link = PoText("Read").font(.body).link(url)
        #expect(link.nsAttributedString.attribute(.link, at: 0, effectiveRange: nil) as? URL == url)
        let interactive = link.onTap {}.onLongPress {}
        #expect(PoText(interactive.nsAttributedString).runs == link.runs)
        #expect(PoText(link.nsAttributedString).runs == link.runs)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func suffixAndTokenUseDifferentDomains(engine: PoText.LayoutEngine) throws {
        let text = PoText {
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
            PoText("END").onTap {}
        }
        let token = PoText("…").onTap {}
        for mode in [PoText.Container.Truncation.middle(token), .head(token)] {
            let layout = engine.layout(text, in: .init(width: 128, lineLimit: 1, truncation: mode))
            #expect(layout.isTruncated)
            #expect(layout.text.string == text.string)
            let suffix = try #require(layout.rects(forUTF16Range: 26..<29).first)
            let hit = try #require(layout.hitTest(.init(x: suffix.midX, y: suffix.midY)))
            #expect(hit.action == text.runs.last?.action)
            #expect(hit.utf16Range == 26..<29)
            #expect(hit.position.origin == .source)
            let rect = try #require(layout.rects(forUTF16Range: 0..<1, in: .token).first)
            let more = try #require(layout.hitTest(.init(x: rect.midX, y: rect.midY)))
            #expect(more.action == token.runs.first?.action)
            #expect(more.position.origin == .token)
            #expect(layout.rects(forUTF16Range: 12..<14).isEmpty)
        }
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func graphemeBoundariesAndMeasurement(engine: PoText.LayoutEngine) {
        let text = PoText(String(repeating: "中文🇨🇳e\u{301}👨‍👩‍👦♥️אבג", count: 12))
        let boundaries = Set(text.string.indices.map { $0.utf16Offset(in: text.string) } + [text.utf16Count])
        for width in stride(from: 4, to: 202, by: 11) {
            for mode in [PoText.Container.Truncation.head(), .middle(), .tail()] {
                let container = PoText.Container(width: CGFloat(width), lineLimit: 2, truncation: mode)
                let layout = engine.layout(text, in: container)
                #expect(layout.size == engine.measure(text, in: container))
                for segment in layout.indexMap.segments where segment.start.origin == .source {
                    #expect(boundaries.contains(segment.start.offset))
                    #expect(boundaries.contains(segment.start.offset + segment.display.count))
                }
            }
        }
    }

    @Test func foundationBridgeKeepsAttachmentMetricsWithoutFactories() {
        let size = CGSize(width: 24, height: 18)
        let text = PoText {
            PoText.attachment(size: size, alignment: .top) { UIView() }
            PoText.attachment(size: size, alignment: .bottom) { CALayer() }
        }
        let imported = PoText(text.nsAttributedString)
        #expect(imported.runs.compactMap { $0.attachment } == [
            PoText.Attachment(.placeholder, size: size, alignment: .top),
            PoText.Attachment(.placeholder, size: size, alignment: .bottom)
        ])
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func repeatedAttachmentPlacement(engine: PoText.LayoutEngine) throws {
        let item = PoText.attachment(size: CGSize(width: 52, height: 32)) { UIView() }
        let layout = engine.layout(PoText { "A"; item; item; "Z" }, in: .init(width: 210))
        let a = try #require(layout.attachments.first)
        let b = try #require(layout.attachments.last)
        #expect(layout.attachments.count == 2)
        #expect(a.rect.width == 52)
        #expect(a.rect.height == 32)
        #expect(a.rect.maxX <= b.rect.minX)
        #expect(a.position != b.position)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func RTLHitTesting(engine: PoText.LayoutEngine) throws {
        let text = PoText("مرحبا بالعالم").onTap {}
        let layout = engine.layout(text, in: .init(width: 240))
        let rect = try #require(layout.rects(forUTF16Range: 0..<1).first)
        #expect(rect.midX > 200)
        #expect(layout.hitTest(CGPoint(x: rect.midX, y: rect.midY))?.position.offset == 0)
        #expect(layout.hitTest(CGPoint(x: 1, y: rect.midY)) == nil)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func oversizeAttachmentDoesNotEscapeContainer(engine: PoText.LayoutEngine) {
        let control = PoText.attachment(size: CGSize(width: 100, height: 24)) { UIView() }
        for mode in [PoText.Container.Truncation.clip, .tail(), .middle(), .head()] {
            let layout = engine.layout(control, in: .init(width: 40, truncation: mode))
            #expect(layout.isTruncated)
            #expect(layout.attachments.isEmpty)
            #expect(layout.size.width <= 40)
        }
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func wideTokenClipsOnlyAtCharacterBoundaries(engine: PoText.LayoutEngine) {
        let text = PoText("ABCDEFGH")
        let token = PoText("👨‍👩‍👦more").onTap {}
        let layout = engine.layout(text, in: .init(width: 30, lineLimit: 1, truncation: .tail(token)))
        #expect(layout.displayedString == "👨‍👩‍👦")
        #expect(layout.indexMap.segments.allSatisfy { $0.start.origin == .token })
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func lineBreaksInsetsAndExclusions(engine: PoText.LayoutEngine) throws {
        let text = PoText("first\nsecond").lineSpacing(8)
        let container = PoText.Container(width: 150, insets: .init(top: 2, left: 5, bottom: 5, right: 2),
                                      exclusions: [CGRect(x: 0, y: 0, width: 42, height: 15)])
        let layout = engine.layout(text, in: container)
        let first = try #require(layout.lines.first)
        let last = try #require(layout.lines.last)
        #expect(layout.lines.count == 2)
        #expect(first.rect.minX == 42)
        #expect(last.rect.minX == 5)
        #expect(last.rect.minY >= first.rect.maxY + 7.99)
        #expect(layout.hitTest(.init(x: 39, y: first.rect.midY)) == nil)
        #expect(layout.displayedString == text.string)
        #expect(engine.measure(text, in: container) == layout.size)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func dynamicFontResolvesAtLayoutTime(engine: PoText.LayoutEngine) {
        let text = PoText("Read").font(.body)
        let container = PoText.Container(width: 300)
        let small = PoText.Environment(traits: .init(preferredContentSizeCategory: .small))
        let large = PoText.Environment(traits: .init(preferredContentSizeCategory: .accessibilityExtraLarge))
        #expect(engine.measure(text, in: container, environment: small).height <
                engine.measure(text, in: container, environment: large).height)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func drawnPixelsMatchHitRegionsAcrossLines(engine: PoText.LayoutEngine) throws {
        let text = PoText {
            PoText("ABC").onTap {}
            "\n"
            PoText("中文").font(.bold(size: 24)).onTap {}
            "\n"
            PoText("👨‍👩‍👦").onTap {}
        }.alignment(.center)
        let container = PoText.Container(width: 240, insets: .init(top: 7, left: 10, bottom: 0, right: 4))
        let layout = engine.layout(text, in: container, environment: .init(scale: 1))
        #expect(layout.lines.count == 3)
        let canvas = try #require(CGContext(data: nil, width: 240, height: 150, bitsPerComponent: 8,
                                            bytesPerRow: 960, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.translateBy(x: 0, y: 150)
        canvas.scaleBy(x: 1, y: -1)
        PoText.Renderer().draw(layout, in: canvas)
        let pixels = try #require(canvas.data).assumingMemoryBound(to: UInt8.self)
        for run in text.runs where run.action != nil {
            let rect = try #require(layout.rects(forUTF16Range: run.utf16Range).first)
            #expect(layout.hitTest(CGPoint(x: rect.midX, y: rect.midY))?.action == run.action)
            var count = 0
            for y in Int(rect.minY)..<Int(rect.maxY) where (0..<150).contains(y) {
                for x in Int(rect.minX)..<Int(rect.maxX) where (0..<240).contains(x) {
                    if pixels[y * 960 + x * 4 + 3] > 0 { count += 1 }
                }
            }
            #expect(count > 20, "Expected ink inside \(run.utf16Range) at \(rect)")
        }
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func attachmentInTruncationToken(engine: PoText.LayoutEngine) throws {
        let token = PoText {
            "…"
            PoText.attachment(size: CGSize(width: 32, height: 24)) { UIView() }.onTap {}
        }
        let text = PoText(String(repeating: "long text ", count: 25))
        let layout = engine.layout(text, in: .init(width: 125, lineLimit: 2, truncation: .tail(token)))
        let item = try #require(layout.attachments.first)
        #expect(item.position.origin == .token)
        #expect(item.rect.maxX <= 125.01)
        #expect(item.rect.maxY <= layout.size.height)
        #expect(layout.hitTest(CGPoint(x: item.rect.midX, y: item.rect.midY))?.action == token.runs.last?.action)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func tokenMayForceAnEarlierBreak(engine: PoText.LayoutEngine) {
        let text = PoText(String(repeating: "0123456789", count: 10)).font(.system(size: 14))
        let token = PoText("more").font(.bold(size: 26))
        let c = PoText.Container(width: 145, height: 39, truncation: .tail(token))
        let layout = engine.layout(text, in: c)
        #expect(layout.lines.count == 1)
        #expect(layout.size.height <= c.height)
        #expect(layout.displayedString.hasSuffix("more"))
        #expect(layout.size == engine.measure(text, in: c))
    }
}

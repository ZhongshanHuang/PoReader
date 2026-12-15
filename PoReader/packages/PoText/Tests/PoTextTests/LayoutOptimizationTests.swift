import Testing
import UIKit
@testable import PoText

@Suite struct LayoutOptimizationTests {
    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func exclusionKeepsTheSameBreaksAsANarrowColumn(engine: PoText.LayoutEngine) {
        let text = PoText(String(repeating: "PoText lays out attributed text with UIKit and attachments. ", count: 160))
        let container = PoText.Container(width: 240, height: 880, truncation: .clip,
                                      exclusions: [CGRect(x: 0, y: 0, width: 40, height: 880)])
        let reference = engine.layout(text, in: .init(width: 200, height: 880, truncation: .clip))
        let actual = engine.layout(text, in: container)
        #expect(actual.lines.count > 30)
        #expect(actual.lines.map(\.displayRange) == reference.lines.map(\.displayRange))
        #expect(actual.lines.allSatisfy { $0.rect.minX == 40 && $0.rect.maxX <= 240.01 })
        #expect(actual.size == engine.measure(text, in: container))
        #if POTEXT_COMPARE_LAYOUT
        func median(_ operation: () -> CGSize) -> Double {
            (0..<7).map { _ in
                let start = CFAbsoluteTimeGetCurrent()
                let size = autoreleasepool(invoking: operation)
                let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
                #expect(size == actual.size)
                return elapsed
            }.sorted()[3]
        }
        let layout = median { engine.layout(text, in: container).size }
        let measure = median { engine.measure(text, in: container) }
        print("Exclusion median (ms), coreText=\(engine == .coreText), lines=\(actual.lines.count), layout=\(layout), measure=\(measure)")
        #endif
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func tallTokenRechecksExclusions(engine: PoText.LayoutEngine) throws {
        let token = PoText.attachment(size: CGSize(width: 40, height: 55)) { UIView() }
        let text = PoText(String(repeating: "PoText test ", count: 50))
        for width: CGFloat in [65, 160] {
            let hole = CGRect(x: 0, y: 29, width: width, height: 50)
            let c = PoText.Container(width: 160, lineLimit: 1, truncation: .tail(token), exclusions: [hole])
            let layout = engine.layout(text, in: c)
            let item = try #require(layout.attachments.first)
            let line = try #require(layout.lines.first)
            #expect(item.position.origin == .token)
            #expect(line.rect.intersection(hole).isEmpty)
            #expect(item.rect.intersection(hole).isEmpty)
            #expect(line.rect.maxX <= 160.01)
            #expect(layout.hitTest(CGPoint(x: item.rect.midX, y: item.rect.midY))?.position == item.position)
            #expect(layout.size == engine.measure(text, in: c))
        }
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func variableHeightAndChangingWidths(engine: PoText.LayoutEngine) throws {
        let text = PoText {
            "first\n"
            PoText("tall").font(.system(size: 35))
            "\n"
            String(repeating: "three four five ", count: 12)
        }
        let holes = [CGRect(x: 0, y: 0, width: 35, height: 36),
                     CGRect(x: 145, y: 48, width: 55, height: 62)]
        let c = PoText.Container(width: 200, exclusions: holes)
        let layout = engine.layout(text, in: c)
        #expect(layout.displayedString == text.string)
        #expect(layout.lines.last?.rect.minX == 0)
        for line in layout.lines {
            #expect(holes.allSatisfy { line.rect.intersection($0).isEmpty })
        }
        #expect(layout.size == engine.measure(text, in: c))
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func unboundedAlignmentAndStringIndices(engine: PoText.LayoutEngine) async throws {
        let text = PoText("👩🏽‍💻 test\nHi").alignment(.right)
        let c = PoText.Container(width: .infinity, insets: .init(top: 0, left: 7, bottom: 0, right: 9))
        let layout = try await text.layout(in: c, engine: engine, environment: .init(scale: 2))
        let first = try #require(layout.lines.first)
        let last = try #require(layout.lines.last)
        #expect(first.rect.maxX <= layout.size.width - 9 + 0.001)
        #expect(abs(first.rect.maxX - last.rect.maxX) < 0.001)
        let range = try #require(text.string.range(of: "Hi"))
        let rects = layout.rects(for: range)
        #expect(!rects.isEmpty)
        #expect(rects == layout.rects(forUTF16Range: (text.utf16Count - 2)..<text.utf16Count))
        let image = try await layout.render()
        #expect(image != nil)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func tileMatchesFullDrawingAcrossLineBoundaries(engine: PoText.LayoutEngine) throws {
        let text = PoText {
            for _ in 0..<30 {
                "A line of "
                PoText("text").baselineOffset(4).foregroundColor(.blue)
                "\n"
            }
        }.textBlockBorder(.init(fillColor: .yellow, cornerRadius: 6))
        let layout = engine.layout(text, in: .init(width: 160), environment: .init(scale: 1))
        let renderer = PoText.Renderer()
        let tile = PoText.Renderer.TileMetrics(layout)
        func pixels(_ metrics: PoText.Renderer.TileMetrics?) throws -> Data {
            let context = try #require(CGContext(data: nil, width: 160, height: 79, bitsPerComponent: 8,
                                                bytesPerRow: 640, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: 296)
            context.scaleBy(x: 1, y: -1)
            renderer.draw(layout, in: context, at: CGPoint(x: 0, y: 9), tile: metrics)
            return Data(bytes: try #require(context.data), count: 640 * 79)
        }
        let expected = try pixels(nil)
        let actual = try pixels(tile)
        #expect(actual == expected)
    }
}

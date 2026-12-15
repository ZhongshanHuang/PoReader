import Testing
import UIKit
@testable import PoText

@MainActor @Suite struct LabelOptimizationTests {
    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func persistentDefaultsPreserveLocalValues(engine: PoText.LayoutEngine) async throws {
        let label = PoLabel("old", engine: engine).font(.system(size: 28)).foregroundColor(.red).alignment(.right)
        label.frame = CGRect(x: 0, y: 0, width: 250, height: 100)
        label.displaysAsynchronously = false
        let text = PoText {
            "New"
            PoText(" local").foregroundColor(.blue).font(.system(size: 12))
        }
        let env = PoText.Environment(traits: label.traitCollection)
        let precomputed = try await text.layout(width: 250, lineLimit: 1, engine: engine, environment: env)
        label.display(precomputed)
        label.layoutIfNeeded()
        let layout = try #require(label.displayedLayout)
        #expect(label.text.runs == text.runs)
        #expect(layout.text.runs[0].style == label.defaultStyle)
        #expect(layout.text.runs[1].style.paint.foreground == .blue)
        #expect(layout.text.runs[1].style.typography.font == .system(size: 12))
        #expect(layout.size.height > precomputed.size.height)
        #expect(layout.size == label.sizeThatFits(label.bounds.size))
        #expect((layout.lines.first?.rect.minX ?? 0) > 100)
        label.text = PoText("reuse")
        label.layoutIfNeeded()
        #expect(label.displayedLayout?.text.runs.first?.style == label.defaultStyle)
        label.defaultStyle.paint.foreground = .green
        label.layoutIfNeeded()
        #expect(label.displayedLayout?.text.runs.first?.style.paint.foreground == .green)
        label.defaultStyle = .init()
        label.layoutIfNeeded()
        #expect(label.displayedLayout?.text.runs == label.text.runs)
    }

    @Test func largeCanvasTilesAndRestoresBitmap() throws {
        let label = PoLabel(PoText("Test").foregroundColor(.black).onTap {}).verticalAlignment(.bottom)
        label.displaysAsynchronously = false
        let scale = PoText.Environment(traits: label.traitCollection).scale
        let height = ceil(CGFloat(PoText.Renderer.maxPixels) / (390 * scale * scale)) + 1
        label.frame = CGRect(x: 0, y: 0, width: 390, height: height)
        label.layoutIfNeeded()
        let snapshot = try #require(label.snapshot)
        #expect(snapshot.image == nil)
        #expect(label.accessibilityLabel == "Test")
        let tile = try #require(label.layer.sublayers?.compactMap { $0 as? TiledTextLayer }.first)
        let point = CGPoint(x: 4, y: height - 10)
        #expect(label.hitTestText(at: point)?.action != nil)
        // Simulate a tile at the bottom of the canvas without allocating the whole bitmap.
        let context = try #require(CGContext(data: nil, width: 80, height: 50, bitsPerComponent: 8,
                                            bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        tile.draw(in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let ink = (0..<(80 * 50)).filter { pixels[$0 * 4 + 3] != 0 }
        #expect(ink.count > 20)
        label.bounds.size.height = 60
        label.layoutIfNeeded()
        #expect(tile.superlayer == nil)
        #expect(label.snapshot?.image != nil)
    }

    @Test func accessibleContentFollowsTheCommittedSnapshot() throws {
        let label = PoLabel("plain")
        label.displaysAsynchronously = false
        label.frame = CGRect(x: 0, y: 0, width: 150, height: 70)
        label.layoutIfNeeded()
        #expect(label.isAccessibilityElement)
        #expect(label.accessibilityTraits.contains(.staticText))
        var selected: String?
        let more = PoText("more").onTap { selected = $0.selectedString }
        label.configuration.truncation = .tail(more)
        label.text = PoText {
            String(repeating: "Word ", count: 30)
            PoText("hidden").onTap {}
        }
        label.layoutIfNeeded()
        #expect(label.accessibilityCustomActions?.map(\.name) == ["more"])
        let action = try #require(label.accessibilityCustomActions?.first)
        let activate = try #require(action.actionHandler)
        #expect(activate(action))
        #expect(selected == "more")
        label.text = PoText {
            "Settings"
            PoText.attachment(size: CGSize(width: 51, height: 31)) { UISwitch() }
        }
        label.layoutIfNeeded()
        #expect(!activate(action))
        #expect(!label.isAccessibilityElement)
        let elements = try #require(label.accessibilityElements)
        #expect(elements.contains { $0 is UISwitch })
        #expect((elements.first as? UIAccessibilityElement)?.accessibilityLabel == "Settings")
        label.text = PoText("again")
        label.layoutIfNeeded()
        #expect(label.isAccessibilityElement)
        #expect(label.accessibilityCustomActions == nil)
        label.isAccessibilityElement = false
        label.text = PoText("changed")
        label.layoutIfNeeded()
        #expect(!label.isAccessibilityElement)
    }
}

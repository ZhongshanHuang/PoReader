import UIKit
import Testing
@testable import PoText

@MainActor
@Suite struct DisplayTests {
    private func makeLabel(_ text: PoText, engine: PoText.LayoutEngine, width: CGFloat = 210) -> PoLabel {
        let label = PoLabel(text, engine: engine, frame: CGRect(x: 0, y: 0, width: width, height: 60))
        label.displaysAsynchronously = false
        label.layoutIfNeeded()
        return label
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func oldPixelsKeepTheirActionsUntilCommit(engine: PoText.LayoutEngine) throws {
        var events = [String]()
        let label = makeLabel(PoText("Read").onTap { events.append("first") }, engine: engine)
        func tap() {
            #expect(label.interaction.begin(CGPoint(x: 5, y: 30), label: label, snapshot: label.snapshot))
            label.interaction.end()
        }
        tap()
        label.displaysAsynchronously = true
        label.text = PoText("Read").onTap { events.append("second") }
        label.layoutIfNeeded()
        tap()
        label.displaysAsynchronously = false
        label.layoutIfNeeded()
        tap()
        #expect(events == ["first", "first", "second"])
        label.text = PoText()
        #expect(label.hitTestText(at: CGPoint(x: 5, y: 30)) == nil)
        #expect(label.snapshot == nil)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func adjacentHandlersSurvivePrelayout(engine: PoText.LayoutEngine) async throws {
        var events = [String]()
        let text = PoText {
            PoText("Go").onTap { events.append("first") }
            PoText("Go").onTap { events.append("second") }
            PoText {
                "Read"
                PoText(" more").underline()
            }.onTap { events.append($0.selectedString) }
        }
        let label = makeLabel(PoText(), engine: engine)
        let layout = try await text.layout(width: 210, lineLimit: 1, engine: engine,
                                             environment: .init(traits: label.traitCollection))
        label.display(layout)
        label.layoutIfNeeded()
        let snapshot = try #require(label.snapshot)
        for offset in [0, 2, 4, 10] {
            let rect = try #require(snapshot.layout.rects(forUTF16Range: offset..<(offset + 1)).first)
            let point = CGPoint(x: rect.midX, y: rect.midY + snapshot.origin.y)
            #expect(label.interaction.begin(point, label: label, snapshot: snapshot))
            label.interaction.end()
        }
        #expect(events == ["first", "second", "Read more", "Read more"])
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func foundationLinkRequiresOptInAndRespectsLocalTap(engine: PoText.LayoutEngine) throws {
        let url = try #require(URL(string: "https://example.com/read"))
        let text = PoText(NSAttributedString(string: "Read", attributes: [.link: url.absoluteString]))
        let label = makeLabel(text, engine: engine)
        let point = CGPoint(x: 6, y: 30)
        #expect(label.hitTestText(at: point)?.action?.link == url)
        #expect(!label.interaction.begin(point, label: label, snapshot: label.snapshot))
        var opened = [URL]()
        label.onOpenURL = { opened.append($0) }
        #expect(label.interaction.begin(point, label: label, snapshot: label.snapshot))
        label.interaction.end()
        var tapped = false
        label.text = text.onTap { tapped = true }
        label.layoutIfNeeded()
        #expect(label.interaction.begin(point, label: label, snapshot: label.snapshot))
        label.interaction.end()
        #expect(tapped)
        #expect(opened == [url])
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func longPressSuppressesTapAndMovementCancels(engine: PoText.LayoutEngine) {
        var events = [String]()
        let text = PoText("Read")
            .onTap { events.append($0.selectedString) }
            .onLongPress { events.append("long") }
        let label = makeLabel(text, engine: engine)
        func begin() {
            #expect(label.interaction.begin(CGPoint(x: 6, y: 30), label: label, snapshot: label.snapshot))
        }
        begin()
        label.interaction.fireLongPress()
        label.interaction.end()
        begin()
        label.interaction.move(CGPoint(x: 40, y: 30))
        label.interaction.end()
        begin()
        label.interaction.end()
        #expect(events == ["long", "Read"])
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func hostedControlAndTokenAreDisjoint(engine: PoText.LayoutEngine) throws {
        let switchSize = UISwitch().sizeThatFits(.zero)
        let text = PoText {
            PoText.attachment(size: switchSize) { UISwitch() }
            "Message with a very long suffix that will disappear"
        }
        let label = makeLabel(text, engine: engine)
        let toggle = try #require(label.subviews.first as? UISwitch)
        var selected: String?
        label.configuration.truncation = .tail(PoText("more").onTap { selected = $0.selectedString })
        label.layoutIfNeeded()
        let snapshot = try #require(label.snapshot)
        let token = try #require(snapshot.layout.rects(forUTF16Range: 0..<4, in: .token).first)
        #expect(toggle.superview === label)
        #expect(toggle.frame.maxX <= token.minX + 0.01)
        let point = CGPoint(x: token.midX, y: token.midY + snapshot.origin.y)
        #expect(label.interaction.begin(point, label: label, snapshot: snapshot))
        label.interaction.end()
        #expect(selected == "more")
        label.bounds.size.width = 50
        label.layoutIfNeeded()
        #expect(toggle.superview == nil)
        label.bounds.size.width = 210
        label.layoutIfNeeded()
        let remounted = try #require(label.subviews.first as? UISwitch)
        #expect(remounted !== toggle)
        label.clearsBeforeDisplay = true
        label.text = PoText("Other")
        #expect(remounted.superview == nil)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func attachmentFactoriesAreLazyAndScopedToEachLabel(engine: PoText.LayoutEngine) async throws {
        var views = [UIView]()
        var layers = [CALayer]()
        let size = CGSize(width: 24, height: 18)
        let item = PoText.attachment(size: size) { () -> UIView in
            let view = UIView()
            views.append(view)
            return view
        }
        let badge = PoText.attachment(size: size, alignment: .bottom) { () -> CALayer in
            let layer = CALayer()
            layers.append(layer)
            return layer
        }
        let text = PoText { item; item; badge }
        let layout = try await text.layout(width: 210, lineLimit: 1, engine: engine)
        _ = try await layout.render()
        #expect(views.isEmpty && layers.isEmpty)

        let first = makeLabel(PoText(), engine: engine)
        first.display(layout)
        first.layoutIfNeeded()
        let second = makeLabel(text, engine: engine)
        try #require(views.count == 4 && layers.count == 2)
        #expect(views[0].superview === first && views[1].superview === first)
        #expect(views[0].frame.maxX <= views[1].frame.minX)
        #expect(views[2].superview === second && views[3].superview === second)
        #expect(layers[0].superlayer === first.layer && layers[1].superlayer === second.layer)

        first.text = text.foregroundColor(.red)
        first.layoutIfNeeded()
        #expect(views.count == 4 && layers.count == 2)
        #expect(views[0].superview === first && layers[0].superlayer === first.layer)
        let replacement = PoText.attachment(size: size) { UIButton() }
        first.text = PoText { replacement; item; badge }
        first.layoutIfNeeded()
        #expect(views[0].superview == nil)
        #expect(views[1].superview === first)
        #expect(first.subviews.contains { $0 is UIButton })
        first.text = PoText()
        #expect(first.subviews.isEmpty && layers[0].superlayer == nil)
        #expect(views[2].superview === second && layers[1].superlayer === second.layer)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func attachmentFactoriesDistinguishSourceAndToken(engine: PoText.LayoutEngine) throws {
        let item = PoText.attachment(size: CGSize(width: 18, height: 20)) { UIView() }
        let text = PoText { item; String(repeating: "long ", count: 40) }
        let label = makeLabel(text, engine: engine)
        label.configuration.truncation = .tail(item)
        label.layoutIfNeeded()
        let layout = try #require(label.displayedLayout)
        #expect(layout.attachments.map(\.position) == [
            PoText.Position(origin: .source, offset: 0), PoText.Position(origin: .token, offset: 0)
        ])
        #expect(label.subviews.count == 2)
        label.configuration.truncation = .clip
        label.layoutIfNeeded()
        #expect(label.subviews.count == 1)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func rapidChangesCommitLatestRequest(engine: PoText.LayoutEngine) async throws {
        let label = makeLabel(PoText("old"), engine: engine)
        label.displaysAsynchronously = true
        for index in 0..<30 {
            label.text = PoText("item \(index)")
            label.layoutIfNeeded()
        }
        for _ in 0..<200 {
            if label.displayedLayout?.text.string == "item 29" { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(label.displayedLayout?.text.string == "item 29")
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func prelayoutReflowsFromOriginalText(engine: PoText.LayoutEngine) async throws {
        let text = PoText(String(repeating: "中文ABC", count: 20))
        let layout = try await text.layout(width: 120, lineLimit: 1, engine: engine)
        let label = makeLabel(PoText(), engine: engine, width: 120)
        label.display(layout)
        label.layoutIfNeeded()
        let before = try #require(label.displayedLayout?.lines.first?.displayRange)
        label.bounds.size.width = 280
        label.layoutIfNeeded()
        let after = try #require(label.displayedLayout?.lines.first?.displayRange)
        #expect(before.count < after.count)
        #expect(label.text.string == text.string)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func restylingReusesGlyphPositionsAndChangesPixels(engine: PoText.LayoutEngine) throws {
        let label = makeLabel(PoText("MMMM").foregroundColor(.red), engine: engine)
        let first = try #require(label.snapshot)
        label.text = label.text.foregroundColor(.blue)
        label.layoutIfNeeded()
        let second = try #require(label.snapshot)
        let original = try #require(first.layout.lines.first?.fragments.first?.batches.first)
        #expect(original.positions == second.layout.lines.first?.fragments.first?.batches.first?.positions)
        let firstImage = try #require(first.image)
        let secondImage = try #require(second.image)
        #expect(firstImage.pngData() != secondImage.pngData())
        #expect(label.sizeThatFits(label.bounds.size) == first.layout.size)
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func cancellationAndConcurrentRendering(engine: PoText.LayoutEngine) async throws {
        let layout = try await PoText("PoText ✅").layout(width: 200, engine: engine)
        let images = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<12 { group.addTask { try await layout.render()?.cgImage != nil } }
            var count = 0
            for try await success in group where success { count += 1 }
            return count
        }
        #expect(images == 12)
        let task = Task { try await layout.render() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(arguments: [PoText.LayoutEngine.coreText, .textKit1])
    func foreignPrelayoutKeepsLabelEngine(engine: PoText.LayoutEngine) throws {
        let label = makeLabel(PoText("old"), engine: engine, width: 180)
        let other: PoText.LayoutEngine = engine == .coreText ? .textKit1 : .coreText
        let text = PoText(String(repeating: "Read more ", count: 10))
        let container = PoText.Container(width: 180, lineLimit: 2, truncation: .middle())
        let environment = PoText.Environment(traits: label.traitCollection)
        let layout = other.layout(text, in: container, environment: environment)
        label.display(layout)
        #expect(label.engine == engine)
        #expect(label.lineLimit == 2)
        #expect(label.text.string == text.string)

        for width: CGFloat in [180, 95] {
            label.bounds.size.width = width
            var proposal = container
            proposal.width = width
            let expected = engine.layout(text, in: proposal, environment: environment)
            #expect(label.sizeThatFits(label.bounds.size) == expected.size)
            label.layoutIfNeeded()
            let displayed = try #require(label.displayedLayout)
            #expect(displayed.engine == engine)
            #expect(displayed.displayedString == expected.displayedString)
            #expect(displayed.lines.map(\.rect) == expected.lines.map(\.rect))
        }
    }
}

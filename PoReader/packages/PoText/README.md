# PoText

PoText builds rich text in Swift, lays it out with Core Text or TextKit 1 and displays it in UIKit.
The package requires Swift Tools 6.4 or later and supports iOS 15 and later.
See [Rendering](Docs/Rendering.md) for ownership, range semantics, limits and tests.

## Compose text

```swift
import PoText
import UIKit

let article = PoText(style: .body.lineSpacing(5)) {
    "Welcome to "
    PoText("PoText").font(.headline).foregroundColor(.systemBlue)
    ". Read the "
    PoText("guide").underline()
        .onTap { print($0.selectedString) }
        .onLongPress { UIPasteboard.general.string = $0.selectedString }
    " for more examples."
}

let label = PoLabel(article).lineLimit(2)
```

A builder produces a `PoText` value. It accepts strings, optional fragments,
conditional branches, loops and Foundation rich text. Local properties override
defaults individually. A modifier applied to a constructed `PoText` updates all runs.
Adjacent plain strings never inherit actions from a previous fragment.

## Reuse a label

`PoLabel.font`, `foregroundColor` and `alignment` now set persistent defaults.
They fill missing attributes when measuring and displaying the content.
Explicit fragment styles win. Assigning new text keeps the defaults.

```swift
let status = PoLabel("Loading").font(.headline).foregroundColor(.secondaryLabel)
status.text = PoText {
    "Ready "
    PoText("Open").foregroundColor(.systemBlue)
}
```

Use properties when configuring an existing view.

```swift
status.font = .body
status.textColor = .secondaryLabel
status.textAlignment = .center
```

Set `label.defaultStyle` to replace all defaults. Use `label.text` for the
original value and `label.displayedLayout?.text` for the committed styles.
To override explicit colors throughout the current text, use
`label.text = label.text.foregroundColor(.red)`.

## Choose a layout engine

Choose an engine when creating a label. Core Text is the default.
The label uses the same engine for measurement, display and reflow.

```swift
let title = PoLabel("Hello")
let detail = PoLabel(article, engine: .textKit1)
let caption = PoLabel(engine: .textKit1) {
    "Read "
    PoText("more").onTap { print("Show details") }
}
```

The attachment demo uses TextKit 1. The truncation demo uses Core Text.

## Truncate and expand

```swift
let more = PoText {
    "… "
    PoText("more").foregroundColor(.systemBlue)
        .onTap { $0.label.lineLimit = nil }
}
label.configuration.truncation = .tail(more)
```

Labels default to `.singleLine`. Standalone containers and `PoText.Container.Configuration()`
default to `.unlimited`. Set `lineLimit` to `nil` for unlimited lines.
Head, middle and tail truncation accept custom text. Both engines use only
the text before the first hard line break in a token.
A hit on a token has origin `.token` and its range
is relative to the token. A visible suffix retains the original source offsets.

## Handle interactions

Attach `onTap` and `onLongPress` directly to a fragment. Both accept a closure
with no arguments or one that receives the label, hit and selected text.
Use `onTap(highlight: .systemYellow)` to customize the pressed color.
A recognized long press consumes the tap. Handlers run on the main actor.
Text and layouts retain their handlers, so use `event.label` or capture a
view controller weakly to avoid a retain cycle.

For links, apply `.link(url)` to the fragment and set `label.onOpenURL` to
handle the URL. The label never opens URLs automatically. An explicit
`onTap` on the same fragment takes precedence.

VoiceOver reads the displayed text and offers custom actions for visible
interactive fragments, including truncation tokens. Hosted controls remain
separately accessible. Supply accessible names in your view factories.

## Measure and precompute

Use `article.sizeThatFits(width: 280, lineLimit: 3)` for a synchronous size query.
Use `PoText.Container(width: 280, configuration: label.configuration)` to match
the view. Calling `display(_:)` replaces the label's current text **and**
configuration, including its line limit.

```swift
let container = PoText.Container(width: 280, lineLimit: 3)
let environment = PoText.Environment(traits: label.traitCollection)
let engine = label.engine
let size = engine.measure(article, in: container, environment: environment)

let layout = try await article.layout(in: container, engine: engine, environment: environment)
label.display(layout)
let rects = layout.rects(forUTF16Range: 0..<7)
let image = try await layout.render()
```

The synchronous engine also offers `layout(_:in:environment:)`. If the layout
comes from a different engine, `label.display(layout)` uses the original text
and constraints to lay it out again with the label's engine.
The width-only shorthand also accepts `engine:`, as in
`try await article.layout(width: 280, engine: .textKit1)`. Standalone
rendering includes image attachments. UIKit controls are hosted only by a view.
Pass the destination trait collection when precomputing from a worker.

For Swift string indices use `layout.rects(for: range)` with a range from
`layout.text.string`. Use `rects(forUTF16Range:in:)` with `run.utf16Range` or `hit.utf16Range`.
Use `text.utf16Count` for the document length in those units.
Precompute with matching styles if you also use label defaults.

Labels exceeding 16 Mi pixels draw in tiles. Standalone `layout.render()`
still returns `nil` above this limit. Draw into an existing context with
`PoText.Renderer().draw(layout, in: context)`.

## Paginate a document

```swift
let pageSize = CGSize(width: 350, height: 700)
article.enumeratePages(in: pageSize, engine: .textKit1) { page in
    print(page.utf16Range, page.size, page.isOversized)
    return true
}
```

Omit `engine:` to use Core Text. Both engines return UTF-16 ranges in the
original string and reuse their typesetter across pages. Return `false` to
stop early. Use the same engine for display, such as
`PoLabel(pageText, engine: .textKit1)`. Preserve a UTF-16 offset when
switching engines because page boundaries may change.

For reading views, use the same font, paragraph style and width, unlimited
lines, top alignment and `.clip`. A paragraph imported with `.byCharWrapping`
wraps at character boundaries. A line wider or taller than the page occupies
a separate page with `isOversized == true`. Allow at least its reported size
or adjust the content before displaying it. Later text starts on the next page.

## Text decorations

Underlines and strikethroughs support dash patterns and `.byWord`. Use
`PoText.Border` for borders and `PoText.Shadow` for shadows. Foundation's
`NSShadow` lacks a blend mode, so reimport uses `.normal`.

```swift
let heading = PoText("New arrivals")
    .underline([.single, .patternDash, .byWord])
    .shadow(.init(color: .gray, blur: 2, blendMode: .multiply))
```

## Attach controls

```swift
let switchSize = UISwitch().sizeThatFits(.zero)
let settings = PoLabel {
    "Notifications "
    PoText.attachment(size: switchSize) { UISwitch() }
    PoText.attachment(size: CGSize(width: 8, height: 8)) { () -> CALayer in
        let dot = CALayer()
        dot.cornerRadius = 4
        dot.backgroundColor = UIColor.systemGreen.cgColor
        return dot
    }
}
```

Return a fresh view or layer on each call. Each label calls the factory on
the main actor when an occurrence becomes visible. Measurement and bitmap
rendering only reserve its space. Keep persistent control state outside the
factory because a hidden attachment may be recreated. Use
`PoText.attachment(image)` to draw a UIImage directly.

## Interoperate

Use `PoText(nsAttributedString)` or `PoText(attributedString)` to import.
Export using `text.nsAttributedString` or `text.attributedString`.
The bridge copies supported font, color, paragraph, stroke, shadow, decoration
and attachment values. Foundation links round-trip as URLs. The bridge drops
unknown attributes and excludes executable handlers in both directions.
Hosted views and layers round-trip through NSAttributedString as placeholders
with their original size and alignment.
Swift AttributedString conversion can drop PoText-specific keys.

Open `PoLabelDemo/PoLabelDemo.xcodeproj` to try the updated examples.

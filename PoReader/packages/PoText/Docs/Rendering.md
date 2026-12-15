# PoText rendering

The library product contains one target, PoText. The former implementation lives
in Tests/TextKitReference as a test dependency. Its original regression cases
are under Tests/PoTextTests/Reference. They exercise the baseline only.
ComparisonTests checks both production engines against that frozen baseline.
LayoutTests and DisplayTests run the same layout and display contracts on
Core Text and TextKit 1. The library has no dependency on the reference target.

## Engine selection

PoText.LayoutEngine is a stateless value. Its two presets select implementations
of the internal LineTypesetter protocol. The default is Core Text. Each layout
request constructs a private typesetter. Both engines provide line breaking,
candidate measurement, final-line shaping and immutable glyph data. Both use
the same paragraph placement, truncation policy, interaction and renderer.

The Core Text backend uses CTTypesetter and CTLine. The TextKit 1 backend
constructs NSTextStorage, NSLayoutManager and NSTextContainer per request,
reusing the native line fragments at the current width. A change in available
width starts a fresh layout for the remaining substring. TextKit's glyph
drawing callback supplies substituted fonts, glyph IDs and positions. The
collector copies them into batches relative to the line baseline. Hit regions
use the line's insertion points when the UTF-16 offsets and positions are
strictly increasing. Otherwise they use enclosing rectangles of glyph ranges.
All mutable native objects stay within the synchronous layout call.

LayoutBuilder checks the top of a row for rectangular exclusions before asking
the backend to shape it. A continuous side exclusion therefore keeps the same
TextKit page across rows. The builder checks the full height after shaping
and after truncation. When the width changes it reshapes the line, increasing
the checked height if necessary. A fully blocked row advances to the first
available exclusion bottom. With unbounded width, alignment uses the widest
occupied extent instead of the backend's finite shaping limit.

TypesettingInput estimates an initial UTF-16 range before building Foundation
attributes. TextKit 1 considers a prefix when the container has a height or
line limit. Core Text considers it for single lines or inputs with at least
128 runs. Uniform multiline text benefits from Core Text's native lazy shaping.
Both engines keep the full input for exclusions. The estimate uses the first
font and available width. It permits paragraph boundaries, spaces in simple
prose and boundaries after CJK ideographs. Without a suitable boundary or
when a line approaches that boundary, layout uses the full input. Head and
middle truncation bridge suffix candidates separately from the original
document, retaining run identifiers, attachment metrics and source offsets.

PoLabel.engine is fixed at initialization and defaults to Core Text.
PoText.Layout.engine records the backend that produced the snapshot, including
after paint-only changes. Line breaks, glyph advances and rounding can differ
between backends. Precompute with the destination label's engine to reuse its
geometry.

## Data flow

1. The builder produces a String and ordered, non-overlapping UTF-16 ranges.
   Swift String and Array provide copy-on-write storage. A run carries typed
   typography, paragraph and paint values, optional interactions, and optional
   image or hosted attachment metadata. Views and layers stay on the main
   actor. Immutable handler references travel with the text and can only be
   invoked on the main actor. Paint stores borders and shadows indirectly.
   Only a nonempty effect allocates storage. Copies share immutable values,
   and changing a nested field replaces the effect in that copy.
2. PoText.LayoutEngine resolves fonts for the supplied traits. Core Text uses
   run delegates for attachment metrics. TextKit 1 uses NSTextAttachment bounds.
   Measurement shares the same line and truncation decisions and skips glyph
   extraction, cluster rectangles and attachment placements. Core Text borrows
   advances and indices during cluster collection when the native run provides
   buffers. Glyphs and positions in a published layout are always owned copies.
3. Truncator rebuilds only the last displayed line. The source remains intact.
   It measures candidate lines including the token, using composed-character
   boundaries. A token wider than the available slot is shortened at a character
   boundary. PoText.IndexMap records the retained prefix, token and suffix. Both
   source and token offsets are logical UTF-16 offsets even for RTL runs.
   Initial layout and restyling both inherit the font and foreground color
   of the last line and cut tokens before their first hard line break.
4. PoText.Layout captures glyphs, fonts, positions and hit regions. CTLine,
   CTTypesetter, delegate objects and CTRun are local to layout. Public
   geometry queries never acquire a lock or invoke the typesetter.
5. PoText.Renderer draws in UIKit coordinates using Core Graphics and Core Text.
   It resolves dynamic colors within the request's traits. The renderer draws
   images. Each label's AttachmentHost invokes the fragment's view or layer
   factory on the main actor. It reuses a mounted object while the factory
   identity, source or token origin, and UTF-16 offset remain the same.
   Removing an occurrence detaches its object. Reusing a fragment in another
   position or label creates a separate object.

## Pagination

`PoText.enumeratePages(in:engine:environment:_:)` defaults to `.coreText`
and also accepts `.textKit1`. Each engine uses its layout prefix policy for
early stopping and can switch once to the full input as enumeration advances.
TextKit 1 reuses one native text container across page boundaries at a fixed
width. LineCursor shares break selection,
paragraph state and spacing with LayoutBuilder. Pagination carries the first
overflowing line onto the next page and resets spacing at page starts.
The callback receives the UTF-16 source range and pixel-rounded occupied size.
It can stop enumeration by returning false. No glyph batches, hit maps, or
per-page images are retained. Only rectangular pages are supported.

Keep the original text and use the same engine, style and environment for display.
A line exceeding the page width or height is emitted alone with
`isOversized == true`. This guarantees progress without consuming text after
an oversized attachment. The caller must enlarge the viewport or scale the
content to show that line. Occupied sizes are rounded up to the pixel grid.
Character wrapping keeps CRLF together. Core Text justifies wrapped lines
except at paragraph endings. A standalone page substring is its own document,
so its last line is also an ending. Different engines can yield different
breaks. Persist a source offset for reading progress.

## Display consistency

PoLabel holds desired content separately from the committed DisplaySnapshot.
A configuration change invalidates the measurement and geometry caches.
When text changes but exact UTF-8 bytes, run boundaries, typography, paragraph
values and attachment metrics match, the label can reuse the existing glyphs.
A color change then redraws with the replacement paint. Replacing a handler
can also reuse geometry. The old handler stays active until the corresponding
snapshot is replaced. Press feedback uses a separate CAShapeLayer.

Each tap or long-press modifier creates one handler shared by the styled runs
in its fragment. Hit testing groups neighboring runs with equal actions.
Separate modifiers create distinct handlers even for identical adjacent text.
Foundation conversion preserves URLs and omits closures. Hosted attachments
become placeholders with the same size and alignment in NSAttributedString.

The label stores a single width measurement and the latest reusable layout.
`display(_:)` adopts the text and configuration. It reuses precomputed geometry
only when the engine, environment, resolved geometry and size constraints match.
PoLabel and the layout engine share `PoText.Container.Configuration`. Labels start with
`.singleLine` and containers with `.unlimited`. LabelLayoutCache owns measurement
and geometry reuse. Measurement inherits defaultStyle only in the ranges
needed for typesetting. The render request resolves the displayed text on its
worker, or inline for synchronous display. Paint-only changes keep the glyphs.
The original text remains available for reflow after resizing.
A label measures height with an unconstrained height proposal, and renders
with its actual bounds. A size query never replaces the displayed snapshot.

The main actor coalesces changes in layoutSubviews. RenderCoordinator cancels
superseded requests and verifies their generation before commit. The view also
checks its current size. The drawing surface, origin, hit map and hosted attachments
change in the same main-actor commit. When the previous image remains visible,
touches consult that image's snapshot. Clearing content, changing size during
layout or opting into clearsBeforeDisplay removes the previous presentation.
Cancel a press when replacing its snapshot. A consumed long press cannot also
trigger a tap.

## Scheduling and limits

The shared scheduler runs up to half the active CPU count, clamped to 1–4 jobs.
Visible requests take priority over queued precomputation. Queued cancellation
removes a pending continuation. Active requests check cancellation between
lines and before commit. An individual Core Text call runs to completion.

The initial budget is 24 Mi pixels of concurrent bitmap allocation. Each
bitmap is capped at 16 Mi pixels. Standalone image requests for empty,
invalid or oversized canvases return nil. Use `PoText.Renderer().draw(layout, in: context)` in an
existing context for custom output sizes.

For a larger label, the worker prepares one immutable layout and estimates
vertical ink overhang. Core Animation draws visible tiles asynchronously,
even if label layout is synchronous. A new snapshot replaces the tiled layer.
Drawing starts at the first potentially visible row, preserving continuous
block borders across tile boundaries. Core Animation tile storage, displayed
images, caches and native layout allocations are outside the scheduler budget.
The label still lays out all rows within its bounds and mounts their controls.

Both engines use the widest free interval per row around rectangular
exclusions. Neither supports arbitrary Bézier exclusion paths or multiple
fragments around a hole. The TextKit 1 backend lacks full justification.
Paragraph properties are taken from the first run of each paragraph.
Foundation import supports a subset of attributes. Hosted views do not appear
in exported bitmaps.
These differences matter when adopting the new API.

## Reproducing validation

From the package root, select an installed simulator and run:

```sh
destination='platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2'
xcodebuild -scheme PoText -destination "$destination" -parallel-testing-enabled NO \
  -configuration Release ENABLE_TESTABILITY=YES OTHER_SWIFT_FLAGS=-DPOTEXT_COMPARE_LAYOUT test
xcodebuild -scheme PoText -destination "$destination" -parallel-testing-enabled NO \
  -enableThreadSanitizer YES test
xcodebuild -project PoLabelDemo/PoLabelDemo.xcodeproj -scheme PoLabelDemo \
  -destination "$destination" -parallel-testing-enabled NO \
  -only-testing:PoLabelDemoUITests/PoLabelDemoUITests/testAttachmentCanToggle \
  -only-testing:PoLabelDemoUITests/PoLabelDemoUITests/testExpandCustomToken test
```

The UI test runner targets iOS 17+ for the installed XCTest runtime. The
library and demo app still target iOS 15.

### Local diagnostic sample

Xcode 27.2, iOS 27.2 iPhone 18 Pro simulator, Release. ComparisonTests uses the
median of 11 layout calls per engine, with input conversion outside the timed
region. All three runs receive the same 17 pt text, spacing and container.
The long case repeats a paragraph 260 times in 220 × 2000 pt. The middle case
repeats it 80 times and limits output to one line in 180 × 28 pt.

| Workload | Core Text before | Core Text after | TextKit 1 before | TextKit 1 after | Frozen TextKit reference |
| --- | ---: | ---: | ---: | ---: | ---: |
| Long text | 1.37 ms | 1.33 ms | 14.54 ms | 3.38 ms | 8.49 ms |
| Middle truncation | 1.82 ms | 0.24 ms | 4.57 ms | 0.65 ms | 11.05 ms |

The before and after columns compare the production engines across the
bounded-input optimization. The reference column comes from the after run.
The production engines prepare glyph batches and hit rectangles during
layout. The reference retains its layout manager for later drawing and queries.

These measurements cover layout only. Exact line breaks and metadata differ
between engines. They give no evidence about frame rate, memory peaks or
real-device latency. The optional seven original XCTest benchmarks remain
behind POTEXT_RUN_PERFORMANCE_TESTS and measure only the reference engine.


### Continuous exclusion benchmark

With `POTEXT_COMPARE_LAYOUT`, LayoutOptimizationTests reports the median of
seven layout and measurement calls per backend. The input has 9,600 UTF-16
units in a 240 × 880 pt column with a 40 pt exclusion down the left edge.
The test compares every displayed line range against a 200 pt column.
On the same iOS 27.2 simulator in Release, TextKit 1 went from about 414 ms
to 6 ms for 43 visible lines after eliminating repeated page creation.
Use these timings as diagnostics. The test asserts geometry independently
of the host's speed.

### Dense styles and early stopping

With `POTEXT_COMPARE_LAYOUT`, `ArchitectureTests.runDensity` varies the number
of alternating color runs over the same 12,288 UTF-16 code units. The one-line
container is 220 pt wide. Pagination stops at the first 220 × 300 pt page.
The label case clears, assigns and calls `sizeThatFits` with a `.body` default.
The source text is constructed outside each timed interval.

Release medians of nine calls, Swift 6.4.2, iOS 27.2 iPhone 18 Pro simulator.
The baseline used the same diagnostic workload against 3fe2090.

| Workload | Before | After |
|---|---:|---:|
| Single line, 1 run | 0.118 ms | 0.120 ms |
| Single line, 128 runs | 0.327 ms | 0.120 ms |
| Single line, 1,024 runs | 1.787 ms | 0.174 ms |
| Single line, 4,096 runs | 7.190 ms | 0.339 ms |
| First page, 4,096 runs | 8.876 ms | 0.638 ms |
| Label assignment and measurement, 4,096 runs | 10.821 ms | 0.321 ms |

In the same configuration, the array element stride of `PoText.Run` changed
from 576 to 320 bytes. This excludes referenced storage, including the
indirect effects. Full input conversion still costs about 5.7 ms at 4,096
runs. The largest gains apply to bounded layouts that can skip hidden runs.
These diagnostics do not measure full-document throughput, device memory
peaks or interactive frame rates.

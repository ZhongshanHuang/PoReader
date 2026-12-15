# PoText rendering

This is the embedded PoText library in PoReader. Only the production target
and pagination tests are included here. For the application benchmark and
test commands see [PoReader pagination](../../../Pagination.md).

## Engine selection

TextLayoutEngine is a stateless value. Its two presets select implementations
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

Large inputs can trigger shaping of a whole paragraph before the first line
is returned. TextKit 1 can start with an estimated prefix when the container
has a height or line limit. Core Text uses this shortcut only for an explicit
one-line limit. Copying a prefix slowed multi-line Core Text in local tests.
Both engines skip the shortcut for exclusions. The estimate uses the first
font and the available width. It allows breaks at paragraph boundaries and
within simple text at spaces or after CJK ideographs. If no suitable boundary
is found or placement approaches the end of the prefix, layout uses the full
input. Truncation always reads the original source, including attachments
and actions in the retained suffix.

PoLabel.engine is fixed at initialization and defaults to Core Text.
TextLayout.engine records the backend that produced the snapshot, including
after paint-only changes. Line breaks, glyph advances and rounding can differ
between backends. Precompute with the destination label's engine to reuse its
geometry.

## Data flow

1. The builder produces a String and ordered, non-overlapping UTF-16 ranges.
   Swift String and Array provide copy-on-write storage. A run carries typed
   typography, paragraph and paint values, optional interactions, and optional
   image or hosted attachment metadata. Views and layers stay on the main
   actor. Immutable handler references travel with the text and can only be
   invoked on the main actor.
2. TextLayoutEngine resolves fonts for the supplied traits. Core Text uses
   run delegates for attachment metrics. TextKit 1 uses NSTextAttachment bounds.
   Measurement shares the same line and truncation decisions and skips glyph
   extraction, cluster rectangles and attachment placements.
3. Truncator rebuilds only the last displayed line. The source remains intact.
   It measures candidate lines including the token, using composed-character
   boundaries. A token wider than the available slot is shortened at a character
   boundary. TextIndexMap records the retained prefix, token and suffix. Both
   source and token offsets are logical UTF-16 offsets even for RTL runs.
4. TextLayout captures glyphs, fonts, positions and hit regions. CTLine,
   CTTypesetter, delegate objects and CTRun are local to layout. Public
   geometry queries never acquire a lock or invoke the typesetter.
5. TextRenderer draws in UIKit coordinates using Core Graphics and Core Text.
   It resolves dynamic colors within the request's traits. The renderer draws
   images. Each label's AttachmentHost invokes the fragment's view or layer
   factory on the main actor. It reuses a mounted object while the factory
   identity, source or token origin, and UTF-16 offset remain the same.
   Removing an occurrence detaches its object. Reusing a fragment in another
   position or label creates a separate object.

## Pagination

`PoText.enumeratePages(in:environment:_:)` walks a single Core Text typesetter.
It shares break selection and line metrics with LayoutBuilder, carries the
first overflowing line onto the next page, and resets spacing at page starts.
The callback receives the UTF-16 source range and pixel-rounded occupied size.
It can stop enumeration by returning false. No glyph batches, hit maps, or
per-page images are retained. Only rectangular pages are supported.

Keep the original text and use the same style and environment for display.
When a page is too small for one line, the paginator emits an oversized line
alone to guarantee progress. The caller must enlarge the viewport to show it.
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
PoLabel.Configuration aliases TextContainer.Configuration. The label merges
defaultStyle into missing attributes once per change and uses that value for
measurement and rendering. Paint-only changes keep the glyphs.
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
invalid or oversized canvases return nil. Use TextRenderer.draw in an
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

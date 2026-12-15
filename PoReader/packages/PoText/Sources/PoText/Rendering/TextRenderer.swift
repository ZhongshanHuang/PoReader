import CoreText
import UIKit

extension PoText {
    public struct Renderer: Sendable {
        public init() {}

        /// Draws in UIKit (top-left) coordinates. Lines already include container insets.
        public func draw(_ layout: Layout, in context: CGContext, at origin: CGPoint = .zero) {
            draw(layout, in: context, at: origin, tile: nil)
        }

        /// Compute this once on the layout worker. Include glyph overhang and
        /// baseline shifts so a tile boundary cannot cut the ink of an adjacent row.
        struct TileMetrics: Sendable {
            var padding: CGFloat = 0
            var hasBorders = false

            init(_ layout: Layout) {
                for line in layout.lines {
                    if Task.isCancelled { return }
                    for fragment in line.fragments {
                        guard let paint = layout.run(at: fragment.range.lowerBound)?.style.paint else { continue }
                        if paint.border != nil || paint.blockBorder != nil { hasBorders = true }
                        let stroke = abs(paint.strokeWidth ?? 0) * fragment.font.pointSize / 100
                        let shadow = paint.shadow.map { abs($0.offset.height) + 4 * $0.blur } ?? 0
                        padding = max(padding, line.rect.minY - fragment.rect.minY, fragment.rect.maxY - line.rect.maxY)
                        for batch in fragment.batches {
                            let box = CTFontGetBoundingBox(batch.font as CTFont)
                            let extent = max(batch.font.pointSize, abs(box.minY), abs(box.maxY))
                            let shift = batch.positions.reduce(CGFloat.zero) { max($0, abs($1.y)) }
                            padding = max(padding, extent + shift + stroke + shadow)
                        }
                    }
                }
            }
        }

        func draw(_ layout: Layout, in context: CGContext, at origin: CGPoint, tile: TileMetrics?) {
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: origin.x, y: origin.y)
            layout.environment.traits.performAsCurrent {
                // Keep block borders continuous across tiles.
                if tile?.hasBorders != false { drawBackgrounds(layout, in: context) }
                let clip = context.boundingBoxOfClipPath
                let start = tile.map { layout.firstLine(endingAfter: clip.minY - $0.padding) } ?? 0
                for line in layout.lines[start...] {
                    if let tile, line.rect.minY >= clip.maxY + tile.padding { break }
                    if Task.isCancelled { return }
                    for fragment in line.fragments {
                        guard let run = layout.run(at: fragment.range.lowerBound) else { continue }
                        if let attachment = run.attachment {
                            if case .image(let image) = attachment.content {
                                UIGraphicsPushContext(context)
                                image.draw(in: fragment.rect)
                                UIGraphicsPopContext()
                            }
                        } else {
                            drawGlyphs(fragment, line: line, paint: run.style.paint, layout: layout, in: context)
                        }
                    }
                }
            }
        }

        private func drawBackgrounds(_ layout: Layout, in context: CGContext) {
            var blocks = [(Border, CGRect)]()
            var borders = [(Border, CGRect)]()
            for line in layout.lines {
                for fragment in line.fragments {
                    guard let paint = layout.run(at: fragment.range.lowerBound)?.style.paint else { continue }
                    if let border = paint.blockBorder {
                        let rect = CGRect(x: layout.container.insets.left, y: line.rect.minY,
                                          width: (layout.container.width.isFinite ? layout.container.width : layout.size.width)
                                              - layout.container.insets.left - layout.container.insets.right,
                                          height: line.rect.height)
                        if let last = blocks.last, last.0 == border, last.1.maxY >= rect.minY - 0.01 {
                            blocks[blocks.count - 1].1 = last.1.union(rect)
                        } else { blocks.append((border, rect)) }
                    }
                    if let border = paint.border {
                        let rect = fragment.rect
                        if let last = borders.last, last.0 == border, last.1.minY == rect.minY,
                           abs(last.1.maxX - rect.minX) < 0.01 {
                            borders[borders.count - 1].1 = last.1.union(rect)
                        } else { borders.append((border, rect)) }
                    }
                }
            }
            for (border, rect) in blocks + borders {
                BorderRenderer.drawBorderRects(in: context, border: border, rects: [rect])
            }
        }

        private func drawGlyphs(_ fragment: GlyphFragment, line: Line, paint: Paint,
                                layout: Layout, in ctx: CGContext) {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            if let background = paint.background {
                ctx.setFillColor(background.cgColor)
                ctx.fill(fragment.rect)
            }
            let foreground = paint.foreground ?? .label
            ctx.setFillColor(foreground.cgColor)
            if let width = paint.strokeWidth, width != 0 {
                ctx.setTextDrawingMode(width > 0 ? .stroke : .fillStroke)
                ctx.setStrokeColor((paint.strokeColor ?? foreground).cgColor)
                ctx.setLineWidth(abs(width) * fragment.font.pointSize / 100)
            }
            let x = line.rect.minX
            ctx.translateBy(x: x, y: line.baseline)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textMatrix = .identity
            ctx.drawWithShadow(paint.shadow) {
                for batch in fragment.batches {
                    CTFontDrawGlyphs(batch.font as CTFont, batch.glyphs, batch.positions, batch.glyphs.count, ctx)
                }
                let font = fragment.font as CTFont
                func decorate(_ decoration: Decoration?, at y: CGFloat) {
                    guard let decoration, decoration.style.rawValue & 0xFF != 0 else { return }
                    let style = decoration.style
                    let thickness = max(0.75, CTFontGetUnderlineThickness(font)) * (style.contains(.thick) ? 2 : 1)
                    ctx.saveGState()
                    defer { ctx.restoreGState() }
                    ctx.setStrokeColor((decoration.color ?? foreground).cgColor)
                    ctx.setLineWidth(thickness)
                    ctx.setLineCap(.butt)
                    ctx.beginPath()
                    let pattern = LineStyle(rawValue: style.rawValue & LineStyle.patternMask.rawValue)
                    BorderRenderer.setLinePattern(in: ctx, style: pattern, width: thickness, phase: 0)

                    func segment(_ rect: CGRect) {
                        guard !rect.isNull, rect.width > 0 else { return }
                        func rule(_ y: CGFloat) {
                            ctx.move(to: CGPoint(x: rect.minX - x, y: y))
                            ctx.addLine(to: CGPoint(x: rect.maxX - x, y: y))
                        }
                        rule(y + thickness / 2)
                        if style.contains(.double) { rule(y - 1.5 * thickness) }
                    }

                    if style.contains(.byWord), let start = layout.indexMap[fragment.range.lowerBound] {
                        // The typesetter splits fragments at source/token boundaries.
                        let string = layout.content(start.origin).string as NSString
                        let spaces = CharacterSet.whitespacesAndNewlines as NSCharacterSet
                        var span = CGRect.null
                        for cluster in fragment.clusters {
                            let offset = start.offset + cluster.range.lowerBound - fragment.range.lowerBound
                            if offset < 0 || offset >= string.length || spaces.characterIsMember(string.character(at: offset)) {
                                segment(span)
                                span = .null
                            } else {
                                span = span.union(cluster.rect)
                            }
                        }
                        segment(span)
                    } else {
                        segment(fragment.rect)
                    }
                    ctx.strokePath()
                }
                decorate(paint.underline, at: CTFontGetUnderlinePosition(font))
                decorate(paint.strikethrough, at: fragment.font.xHeight * 0.5)
            }
        }

        static let maxPixels = 16 * 1024 * 1024

        static func exceedsBitmapLimit(_ size: CGSize, scale: CGFloat) -> Bool {
            ceil(size.width * scale) * ceil(size.height * scale) > CGFloat(maxPixels)
        }

        func image(_ layout: Layout, size: CGSize, origin: CGPoint) -> UIImage? {
            let scale = layout.environment.scale
            guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
                  !Self.exceedsBitmapLimit(size, scale: scale), !Task.isCancelled else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: size, format: format).image {
                draw(layout, in: $0.cgContext, at: origin)
            }
        }
    }
}

import XCTest
@testable import PoReader

@MainActor
final class ChineseNovelChapterParserTests: XCTestCase {
    private func assertMatchesLegacy(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        let text = value as NSString
        let expected = LegacyChapterParser.parse(text: text)
        let actual = ChineseNovelChapterParser.parse(text: text)
        XCTAssertEqual(actual.map(\.title), expected.map(\.title), file: file, line: line)
        XCTAssertEqual(actual.map(\.range), expected.map(\.range), file: file, line: line)
        XCTAssertEqual(actual.map(\.idx), expected.map(\.idx), file: file, line: line)
    }

    func testTitleFormsAndWhitespaceMatchLegacy() {
        let numbers = Array("0123456789０１２３４５６７８９零〇一二两三四五六七八九十百千万亿壹贰叁肆伍陆柒捌玖拾佰仟萬億").map(String.init)
        let special = ["序章", "序言", "前言", "楔子", "引子", "尾声", "后记", "终章", "大结局", "作品相关", "上架感言", "番外", "番外篇 一", "番外卷９"]
        let titles = numbers.flatMap { ["第\($0)章 风起", "\($0)回 归来", "第\($0)卷", "正文 第\($0)部 第十二篇 启程"] } + special
        let whitespace = ["", " ", "\t", "　", "\u{FEFF}", "\u{00A0}", "\u{2003}", "\u{200B}", "\u{202F}", "\u{000B}", "\u{000C}"]
        for title in titles {
            for padding in whitespace {
                let input = padding + title + padding + "\n" + String(repeating: "正文风雪。", count: 30)
                assertMatchesLegacy(input)
            }
        }
        for title in ["他推门入城", "一阵风吹来", "正文如此", "第一章 😀", "\u{D7FF}未知", "\u{10000}未知", "第1章 " + String(repeating: "字", count: 50)] {
            assertMatchesLegacy(title + "\n正文")
        }
        let actual = ChineseNovelChapterParser.parse(text: "第一章 起风\n正文" as NSString)
        XCTAssertEqual(actual.map(\.title), ["第一章 起风"])
        XCTAssertEqual(actual.map(\.range), [NSRange(location: 0, length: 9)])
    }

    func testUnicodeTitleRegressionsMatchLegacy() {
        for title in [
            "\u{200B}第一章 起风\u{200B}",
            "第\u{000B}一章 起风", "第一章 风\u{000B}起",
            "正文\u{000B}第一章 起风", "番外\u{000B}一",
            // Zero-width spaces are trimmed at the edges, not accepted inside a title.
            "第\u{200B}一章 起风", "第一章 风\u{200B}起",
        ] {
            assertMatchesLegacy(title + "\n正文")
        }
        // Include Han characters outside the CJK extension blocks, block boundaries,
        // unassigned gaps and non-Han supplementary characters. ICU is the oracle.
        for scalar: UInt32 in [
            0x16FE2, 0x16FE3, 0x16FF0, 0x1F600, 0x20000,
            0x2A6DF, 0x2A6E0, 0x2EE60, 0x2F800, 0x2FA1D, 0x2FA1E, 0x2FA1F,
            0x30000, 0x323AF, 0x323B0,
        ] {
            let character = String(UnicodeScalar(scalar)!)
            assertMatchesLegacy("第一章 " + character + "\n正文")
            assertMatchesLegacy("番外 " + character + "\n正文")
        }
    }

    // URL-related words are now allowed in valid titles, intentionally differing
    // from the frozen legacy parser used by the equivalence tests.
    func testTitlesContainingURLWordsAreAccepted() {
        for title in ["第一章 HTTP协议", "第九章 http", "序章 WWW.", "第一章 hTtP故事", "后记 www.附录"] {
            let text = (title + "\n正文") as NSString
            let chapters = ChineseNovelChapterParser.parse(text: text)
            XCTAssertEqual(chapters.map(\.title), [title])
            XCTAssertEqual(chapters.map(\.range), [NSRange(location: 0, length: text.length)])
        }
        for line in ["http", "www.example.com"] {
            XCTAssertEqual(ChineseNovelChapterParser.parse(text: line as NSString).map(\.title), [nil])
        }
    }

    func testLineSeparatorsCatalogAndOffsetsMatchLegacy() {
        for separator in ["\n", "\r", "\r\n", "\u{0085}", "\u{2028}", "\u{2029}", "\u{000B}", "\u{000C}"] {
            let body = String(repeating: "风雪压城时，他终于回到了长安。", count: 20)
            let titles = ["第一章 起风", "第二章 入城", "番外 旧梦"]
            for prefix in ["", "序言说明" + body, "目录" + separator + titles.joined(separator: separator) + separator] {
                let book = prefix + separator + titles.map { "　\($0)　" + separator + body }.joined(separator: separator) + separator
                assertMatchesLegacy(book)
            }
        }
        for text in ["", "\n", "\r\n\n", "   \t　", "第一章 起风", "\u{FEFF}第一章 起风\n正文", "前言\r第一章\n\u{2028}第二章\u{2029}尾声"] {
            assertMatchesLegacy(text)
        }
    }

    func testLongChaptersAndFallbackBoundaries() {
        // Recognized chapters and fallback text intentionally use different limits.
        for (length, expectedFallbackCount) in [(9999, 1), (10000, 1), (10001, 1), (18000, 2), (18001, 2), (20050, 2)] {
            let fallbackText = String(repeating: "字", count: length) as NSString
            let fallbackChapters = ChineseNovelChapterParser.parse(text: fallbackText)
            XCTAssertEqual(fallbackChapters.count, expectedFallbackCount, "length=\(length)")
            XCTAssertEqual(fallbackChapters.first?.range.location, 0)
            XCTAssertEqual(fallbackChapters.last?.range.upperBound, fallbackText.length)
            for idx in 1..<fallbackChapters.count {
                XCTAssertEqual(fallbackChapters[idx].range.location, fallbackChapters[idx - 1].range.upperBound)
            }
            if length == 20050 {
                XCTAssertEqual(fallbackChapters.map(\.range.length), [10000, 10050])
            }
        }
        for length in [9999, 10000, 10001, 18000, 18001] {
            let title = "第一章 起风\n"
            assertMatchesLegacy(title + String(repeating: "字", count: length - title.utf16.count))
        }
        for unit in ["无标题长文本", "😀e\u{301}👨‍👩‍👧‍👦", "他走进城门。\r\n"] {
            let text = String(repeating: unit, count: 7000) as NSString
            let chapters = ChineseNovelChapterParser.parse(text: text)
            XCTAssertEqual(chapters.first?.range.location, 0)
            XCTAssertEqual(chapters.last?.range.upperBound, text.length)
            for idx in 1..<chapters.count {
                XCTAssertEqual(chapters[idx].range.location, chapters[idx - 1].range.upperBound)
                // Ensure composed character sequences are never split mid-cluster.
                let boundary = chapters[idx].range.location
                XCTAssertEqual(text.rangeOfComposedCharacterSequence(at: boundary).location, boundary)
            }
        }
        for separator in ["\u{2028}", "\u{2029}"] {
            let line = "山河故人。" + separator
            let text = String(repeating: line, count: 4000) as NSString
            let chapters = ChineseNovelChapterParser.parse(text: text)
            XCTAssertGreaterThan(chapters.count, 1)
            for idx in 0..<(chapters.count - 1) {
                let end = chapters[idx].range.upperBound
                let scalarBeforeEnd = text.substring(with: NSRange(location: end - 1, length: 1))
                XCTAssertEqual(scalarBeforeEnd, separator)
            }
        }
    }

    func testGeneratedBooksInvariants() {
        var state: UInt64 = 0x12345678
        func next(_ upperBound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 32) % UInt64(upperBound))
        }
        let lines = ["第一章 起风", "一章 旧梦", "第１２卷 第三章 入城", "正文 第两回 归来", "番外篇 二", "目录", "尾声", "他走进城门，灯火渐次亮起。", "一阵风吹来。", "😀emoji e\u{301}", "", "www.example.com", "第一章 协议", String(repeating: "正文", count: 60)]
        let separators = ["\n", "\r", "\r\n", "\u{0085}", "\u{2028}", "\u{2029}"]
        let padding = ["", "\t", "　", "\u{FEFF}", "\u{00A0}", "\u{200B}"]
        for _ in 0..<300 {
            var book = ""
            for _ in 0..<(20 + next(180)) {
                book += padding[next(padding.count)] + lines[next(lines.count)] + padding[next(padding.count)] + separators[next(separators.count)]
            }
            let nsBook = book as NSString
            let chapters = ChineseNovelChapterParser.parse(text: nsBook)
            XCTAssertFalse(chapters.isEmpty)
            XCTAssertEqual(chapters.last?.range.upperBound, nsBook.length)
            XCTAssertEqual(chapters.map(\.idx), Array(0..<chapters.count))
            for idx in 1..<chapters.count {
                XCTAssertEqual(chapters[idx].range.location, chapters[idx - 1].range.upperBound)
                XCTAssertGreaterThan(chapters[idx].range.length, 0)
            }
        }
    }

    func testSIMDLineBoundariesMatchLegacy() {
        let body = String(repeating: "正文风雪。", count: 40)
        // Cover both SIMD halves, block ends, scalar remainders and CRLF crossing a block.
        for length in 0...65 {
            for separator in ["\n", "\r", "\r\n", "\u{0085}", "\u{2028}", "\u{2029}"] {
                let prefix = String(repeating: "字", count: length)
                let book = prefix + separator + "第一章 起风" + separator + body + separator + "第二章 入城"
                assertMatchesLegacy(book)
                assertMatchesLegacy(prefix + separator)
            }
        }
        for length in 0...32 {
            // Multiple different terminators in one block must still pick the earliest.
            assertMatchesLegacy(String(repeating: "字", count: length) + "\u{2029}序章\r\n正文\u{0085}第一章\n" + body)
        }
    }

    func testTitlePositionSetsAndTailLimits() {
        let diHeads = ["第一章", "第十二卷 第三章", "正文 第两部 12篇"]
        for head in diHeads {
            for separator in ["", " ", "：", "\t—\t", "\u{000B}", "\u{200B}"] {
                for length in [0, 1, 35, 36, 37, 47, 48, 49] {
                    assertMatchesLegacy(head + separator + String(repeating: "字", count: length) + "\n正文")
                }
            }
        }
        let boundaryRequiredHeads = ["第1卷", "12章", "番外", "番外篇", "序言", "作品相关"]
        for head in boundaryRequiredHeads {
            for separator in [" ", "：", "\t—\t", "\u{000B}", "\u{200B}"] {
                for length in [0, 1, 35, 36, 37, 47, 48, 49] {
                    assertMatchesLegacy(head + separator + String(repeating: "字", count: length) + "\n正文")
                }
            }
            // Empty separator with trailing text lacks a boundary and must be rejected.
            XCTAssertEqual(ChineseNovelChapterParser.parse(text: (head + "字\n正文") as NSString).map(\.title), [nil])
        }
        for length in [0, 1, 35, 36, 37, 47, 48, 49] {
            for separator in [" ", "：", "\t—\t", "\u{000B}", "\u{200B}"] {
                assertMatchesLegacy("番外篇 十二" + separator + String(repeating: "字", count: length) + "\n正文")
            }
        }
        for invalidHead in ["第", "第第1章", "正文正文 第一章"] {
            XCTAssertEqual(ChineseNovelChapterParser.parse(text: (invalidHead + " 起风\n正文") as NSString).map(\.title), [nil])
        }
    }

    func testProseMentioningCatalogBeforeFirstChapterIsPreserved() {
        let prose = String(repeating: "他翻开桌上的目录，仔细核对着上面泛黄的字迹。", count: 6)
        let book = "\(prose)\n第一章 起风\n\(String(repeating: "风雪压城。", count: 30))" as NSString
        let chapters = ChineseNovelChapterParser.parse(text: book)

        XCTAssertEqual(chapters.map(\.title), ["序言", "第一章 起风"])
        XCTAssertTrue(chapters[0].content.contains("目录"))
    }

    func testFrontVolumePrologueAndFirstChapterArePreserved() {
        let body = String(repeating: "风雪压城时，他终于回到了长安。", count: 25)
        let book = """
        第一卷 启程
        序章 黎明
        第一章 起风
        \(body)
        第二章 入城
        \(body)
        """ as NSString
        let chapters = ChineseNovelChapterParser.parse(text: book)

        XCTAssertEqual(chapters.map(\.title), ["第一卷 启程", "序章 黎明", "第一章 起风", "第二章 入城"])
    }

    func testFalsePositiveProseSentencesAreRejected() {
        let falsePositives = [
            "一回头，看见了他。",
            "两回事",
            "三篇文章都写完了。",
            "前言不搭后语。",
            "大结局还没到呢！",
            "尾声渐渐消散。",
            "第一回见到你。",
            "第一回见到你，我就知道",
            "第三集更好看。",
            "第一章 他推门进去了。",
        ]
        for line in falsePositives {
            let book = (line + "\n" + String(repeating: "正文内容。", count: 30)) as NSString
            XCTAssertEqual(ChineseNovelChapterParser.parse(text: book).map(\.title), [nil], "Unexpected match for: \(line)")
        }
    }

    func testExpandedFormatsTraditionalDecoratedAndEnglish() {
        let body = String(repeating: "风雪压城时，他终于回到了长安。", count: 15)
        let validTitles = [
            "第一章 等等……",
            "第二章 闲聊～",
            "第三章 「初遇」",
            "第四章 加更（1/3）",
            "第五章 ‘约定’",
            "第六章 ＡＢＣ计划",
            "第１節 序幕",
            "第三话 归来",
            "第四話 重逢",
            "第五幕 落雪",
            "終章 落幕",
            "後記",
            "尾聲",
            "大結局",
            "作品相關",
            "正文卷 第一章 启程",
            "【第一章 起风】",
            "《第二章 入城》",
            "=== 第三章 归来 ===",
            "☆、第四章 黎明",
            "Chapter 1: Dawn",
            "chapter 2 - Dusk",
            "Ch.3 Night",
            "Ch 4",
            "Prologue",
            "Epilogue",
            "Interlude 1",
        ]
        let book = validTitles.map { "\($0)\n\(body)" }.joined(separator: "\n") as NSString
        let chapters = ChineseNovelChapterParser.parse(text: book)
        XCTAssertEqual(chapters.map(\.title), validTitles)

        // Ensure wrapper/decoration characters do not leak into the previous chapter.
        for idx in 1..<chapters.count {
            XCTAssertFalse(chapters[idx - 1].content.hasSuffix("【"))
            XCTAssertFalse(chapters[idx - 1].content.hasSuffix("==="))
            XCTAssertFalse(chapters[idx - 1].content.hasSuffix("☆"))
        }

        for invalidEnglish in ["China is vast", "Childhood memories", "Chapters of life"] {
            XCTAssertEqual(ChineseNovelChapterParser.parse(text: "\(invalidEnglish)\n\(body)" as NSString).map(\.title), [nil])
        }
    }

    func testPass2NumericAndListFallback() {
        let body = String(repeating: "风雪压城时，他终于回到了长安。街上灯火渐次亮起，夜色深沉。", count: 12)

        let numericBook = """
        001 起风
        \(body)
        002 入城
        \(body)
        003 归来
        \(body)
        """ as NSString
        XCTAssertEqual(ChineseNovelChapterParser.parse(text: numericBook).map(\.title), ["001 起风", "002 入城", "003 归来"])

        let bracketedBook = """
        （1）起风
        \(body)
        （2）入城
        \(body)
        """ as NSString
        XCTAssertEqual(ChineseNovelChapterParser.parse(text: bracketedBook).map(\.title), ["（1）起风", "（2）入城"])

        let chineseListBook = """
        一、起风
        \(body)
        二、入城
        \(body)
        """ as NSString
        XCTAssertEqual(ChineseNovelChapterParser.parse(text: chineseListBook).map(\.title), ["一、起风", "二、入城"])

        // Books with normal 第X章 markers must not be hijacked by an inline numbered list.
        let normalBook = """
        第一章 采购
        \(body)
        1. 苹果
        2. 香蕉
        3. 橘子
        第二章 出发
        \(body)
        """ as NSString
        XCTAssertEqual(ChineseNovelChapterParser.parse(text: normalBook).map(\.title), ["第一章 采购", "第二章 出发"])

        // Short prose list (< 200 chars/chapter) must not trigger Pass 2.
        let shortList = "1. 第一条\n2. 第二条\n3. 第三条\n短文结束。" as NSString
        XCTAssertEqual(ChineseNovelChapterParser.parse(text: shortList).map(\.title), [nil])
    }

    func testChunkedUTF16StreamingMatchesDirect() {
        let unit = "他推门入城，街上灯火渐次亮起。\r\n"
        let prefixLen = 65535 - "第一章 跨界\r\n".utf16.count
        var builder = "第一章 跨界\r\n"
        while builder.utf16.count < prefixLen {
            builder += unit
        }
        let remainder = 65535 - builder.utf16.count
        if remainder > 0 {
            builder += String(repeating: "风", count: remainder)
        }
        // Place \r at exact UTF-16 index 65535 and \n at 65536 across the chunk boundary.
        builder += "\r\n第二章 边界之后\r\n"
        builder += String(repeating: unit, count: 4000)
        builder += "\n第三章 尾声前夜\n正文结束。"

        let nsText = builder as NSString
        XCTAssertGreaterThan(nsText.length, 130_000)

        let direct = ChineseNovelChapterParser.parseDescriptors(text: nsText, forceChunked: false)
        let chunked = ChineseNovelChapterParser.parseDescriptors(text: nsText, forceChunked: true)
        XCTAssertEqual(chunked, direct)
        var uniqueTitles: [String] = []
        for descriptor in chunked {
            if let title = descriptor.title, uniqueTitles.last != title {
                uniqueTitles.append(title)
            }
        }
        XCTAssertEqual(uniqueTitles, ["第一章 跨界", "第二章 边界之后", "第三章 尾声前夜"])
    }

    func testDetachedParsingAndAsyncReaderDataSourceLoad() async throws {
        let body = String(repeating: "风雪压城时，他终于回到了长安。\n", count: 20)
        let text = "第一章 起风\n\(body)\n第二章 入城\n\(body)"
        let nsText = text as NSString

        let descriptors = await Task.detached {
            ChineseNovelChapterParser.parseDescriptors(text: nsText)
        }.value
        XCTAssertEqual(descriptors.map(\.title), ["第一章 起风", "第二章 入城"])

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("txt")
        try text.data(using: .utf8)!.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let dataSource = ReaderDataSource()
        dataSource.sourcePath = url
        await dataSource.loadChapters()
        XCTAssertEqual(dataSource.chapters.map(\.title), ["第一章 起风", "第二章 入城"])
    }

    // Opt in with OTHER_SWIFT_FLAGS='$(inherited) -DPOREADER_PROFILE_CHAPTERS'.
    // Measures chapter parsing only; disk reads, decoding and pagination are excluded.
    func testChapterParsingPerformance() throws {
        #if !POREADER_PROFILE_CHAPTERS
        throw XCTSkip("Build with -DPOREADER_PROFILE_CHAPTERS to benchmark chapter parsing.")
        #else
        let shortBody = String(repeating: "他推门入城，街上灯火渐次亮起。\n", count: 200)
        let longBody = String(repeating: "他推门入城，街上灯火渐次亮起。", count: 200) + "\n"
        var rows = [[String: Any]]()
        for (name, body, count, hasTitles) in [
            ("short_lines_160k", shortBody, 50, true),
            ("short_lines_1_6m", shortBody, 500, true),
            ("short_lines_8m", shortBody, 2500, true),
            ("long_lines_1_5m", longBody, 500, true),
            ("no_titles_1_6m", shortBody, 500, false),
            ("no_line_breaks_1_5m", String(repeating: "风雪压城。", count: 300000), 1, false),
            ("title_like_body_1_6m", shortBody.replacingOccurrences(of: "他推门", with: "一阵风"), 500, true)
        ] {
            let text = (1...count).map { (hasTitles ? "第\($0)章 风起青萍\n" : "") + body }.joined() as NSString
            let expected = LegacyChapterParser.parse(text: text)
            _ = ChineseNovelChapterParser.parse(text: text)
            var samples = [[Double](), [Double]()]
            for repetition in 0..<5 {
                for strategy in (repetition.isMultiple(of: 2) ? [0, 1] : [1, 0]) {
                    let start = CFAbsoluteTimeGetCurrent()
                    let actual = strategy == 0 ? LegacyChapterParser.parse(text: text) : ChineseNovelChapterParser.parse(text: text)
                    samples[strategy].append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                    XCTAssertEqual(actual.map(\.title), expected.map(\.title))
                    XCTAssertEqual(actual.map(\.range), expected.map(\.range))
                }
            }
            let before = samples[0].sorted()[2]
            let after = samples[1].sorted()[2]
            rows.append(["fixture": name, "utf16_length": text.length, "chapters": expected.count,
                         "baseline_ms": samples[0], "optimized_ms": samples[1],
                         "baseline_median_ms": before, "optimized_median_ms": after, "speedup": before / after])
            print("CHAPTER_PROFILE \(name) utf16=\(text.length) chapters=\(expected.count) before=\(before) after=\(after) speedup=\(before / after)")
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
        attachment.name = "chapter-parsing-profile.json"
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }
}

// Frozen pre-optimization implementation: independent oracle for title and UTF-16
// range equivalence, including catalog filtering and fallback chapter splitting.

@MainActor
private enum LegacyChapterParser {
    private struct Marker {
        let title: String
        let titleRange: NSRange
    }

    private static let targetChapterLength = 10000
    private static let maxChapterLength = 18000
    private static let splitSearchWindow = 2000
    private static let catalogDistance = 120
    private static let maxTitleLength = 48

    private static let chapterNumberToken = #"0-9０-９零〇一二两三四五六七八九十百千万亿壹贰叁肆伍陆柒捌玖拾佰仟萬億"#
    private static let titleTailToken = #"[\p{Han}A-Za-z0-9０-９\s《》“”"'\(\)（）【】\[\]·,:：，。！？!?、.．\-—－]{0,36}"#

    private static let numberedTitleExpression = try! NSRegularExpression(
        pattern: #"^(?:正文\s*)?(?:(?:第\s*[\#(chapterNumberToken)]+\s*[卷部集]\s*)?(?:第\s*)?[\#(chapterNumberToken)]+\s*[章节回篇]|第\s*[\#(chapterNumberToken)]+\s*[卷部集])(?:\s*[:：、.．·\-—－]\s*|\s+)?\#(titleTailToken)$"#
    )
    private static let specialTitleExpression = try! NSRegularExpression(
        pattern: #"^(?:正文\s*)?(?:序章|序言|前言|楔子|引子|尾声|后记|终章|大结局|作品相关|上架感言|番外(?:篇|卷)?(?:\s*[\#(chapterNumberToken)]+)?)(?:\s*[:：、.．·\-—－]\s*|\s+)?\#(titleTailToken)$"#
    )

    static func parse(text: NSString) -> [ChapterModel] {
        let markers = removeCatalogMarkers(from: collectMarkers(in: text), textLength: text.length)
        if !markers.isEmpty {
            return buildChapters(from: markers, text: text)
        }
        return buildFallbackChapters(in: text)
    }

    private static func collectMarkers(in text: NSString) -> [Marker] {
        let fullRange = NSRange(location: 0, length: text.length)
        var markers: [Marker] = []

        text.enumerateSubstrings(in: fullRange, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            let titleRange = trimmedRange(in: text, range: lineRange)
            guard titleRange.length > 0, titleRange.length <= maxTitleLength else { return }

            let title = text.substring(with: titleRange)
            guard isChapterTitle(title) else { return }
            markers.append(Marker(title: title, titleRange: titleRange))
        }
        return markers
    }

    private static func isChapterTitle(_ title: String) -> Bool {
        let value = title.replacingOccurrences(of: "　", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nsValue = value as NSString
        let range = NSRange(location: 0, length: nsValue.length)
        guard range.length > 0, range.length <= maxTitleLength else { return false }

        if value.localizedCaseInsensitiveContains("http") ||
            value.localizedCaseInsensitiveContains("www.") {
            return false
        }

        return numberedTitleExpression.firstMatch(in: value, range: range) != nil ||
            specialTitleExpression.firstMatch(in: value, range: range) != nil
    }

    private static func removeCatalogMarkers(from markers: [Marker], textLength: Int) -> [Marker] {
        guard markers.count >= 3 else { return markers }

        var ignored = Set<Int>()
        var clusterStart = 0
        var clusterTitles: Set<String> = [markers[0].title]

        func closeCluster(at end: Int) {
            guard end - clusterStart + 1 >= 3 else { return }
            let clusterLocation = markers[clusterStart].titleRange.location
            let isFrontCatalog = clusterLocation < min(80000, max(textLength / 4, 1))
            if isFrontCatalog || end - clusterStart + 1 >= 8 {
                for idx in clusterStart...end {
                    ignored.insert(idx)
                }
            }
        }

        for idx in 1..<markers.count {
            let distance = markers[idx].titleRange.location - markers[idx - 1].titleRange.upperBound
            if distance <= catalogDistance, clusterTitles.contains(markers[idx].title) {
                closeCluster(at: idx - 1)
                clusterStart = idx
                clusterTitles = [markers[idx].title]
                continue
            }

            if distance > catalogDistance {
                closeCluster(at: idx - 1)
                clusterStart = idx
                clusterTitles = [markers[idx].title]
            } else {
                clusterTitles.insert(markers[idx].title)
            }
        }
        closeCluster(at: markers.count - 1)

        return markers.enumerated().compactMap { ignored.contains($0.offset) ? nil : $0.element }
    }

    private static func buildChapters(from markers: [Marker], text: NSString) -> [ChapterModel] {
        var chapters: [ChapterModel] = []
        var firstStart = markers[0].titleRange.location
        let prefixContainsCatalog = firstStart > 0 && text.substring(with: NSRange(location: 0, length: firstStart)).contains("目录")

        if firstStart > 100, !prefixContainsCatalog {
            appendChapter(title: "序言", sourceText: text, range: NSRange(location: 0, length: firstStart), to: &chapters)
        } else if !prefixContainsCatalog {
            firstStart = 0
        }

        for idx in markers.indices {
            let marker = markers[idx]
            let start = idx == markers.startIndex ? firstStart : marker.titleRange.location
            let end = idx == markers.index(before: markers.endIndex) ? text.length : markers[markers.index(after: idx)].titleRange.location
            appendChapter(title: marker.title, sourceText: text, range: NSRange(location: start, length: end - start), to: &chapters)
        }
        return chapters
    }

    private static func buildFallbackChapters(in text: NSString) -> [ChapterModel] {
        var chapters: [ChapterModel] = []
        var location = 0

        while location < text.length {
            let split = splitLocation(in: text, from: location, upperBound: text.length)
            appendChapter(title: nil,
                          sourceText: text,
                          range: NSRange(location: location, length: split - location),
                          to: &chapters)
            location = split
        }
        return chapters
    }

    private static func appendChapter(title: String?, sourceText: NSString, range: NSRange, to chapters: inout [ChapterModel]) {
        guard range.length > 0 else { return }

        if range.length <= maxChapterLength {
            chapters.append(ChapterModel(idx: chapters.count, title: title, sourceText: sourceText, range: range))
            return
        }

        var location = range.location
        let upperBound = range.upperBound
        while location < upperBound {
            let split = splitLocation(in: sourceText, from: location, upperBound: upperBound)
            chapters.append(ChapterModel(idx: chapters.count,
                                         title: title,
                                         sourceText: sourceText,
                                         range: NSRange(location: location, length: split - location)))
            location = split
        }
    }

    private static func splitLocation(in text: NSString, from start: Int, upperBound: Int) -> Int {
        let desired = min(start + targetChapterLength, upperBound)
        if desired >= upperBound { return upperBound }

        let lowerBound = max(start + 1, desired - splitSearchWindow)
        if let backward = lineBreakLocation(in: text, from: min(desired, upperBound - 1), through: lowerBound, upperBound: upperBound, reversed: true),
           backward > start {
            return backward
        }

        let forwardBound = min(upperBound - 1, desired + splitSearchWindow)
        if let forward = lineBreakLocation(in: text, from: desired, through: forwardBound, upperBound: upperBound, reversed: false),
           forward > start {
            return forward
        }

        return composedCharacterBoundary(in: text, proposed: desired, from: start, upperBound: upperBound)
    }

    private static func lineBreakLocation(in text: NSString, from start: Int, through end: Int, upperBound: Int, reversed: Bool) -> Int? {
        if reversed {
            var idx = start
            while idx >= end {
                if let location = locationAfterLineBreak(in: text, at: idx, upperBound: upperBound) {
                    return location
                }
                idx -= 1
            }
        } else {
            var idx = start
            while idx <= end {
                if let location = locationAfterLineBreak(in: text, at: idx, upperBound: upperBound) {
                    return location
                }
                idx += 1
            }
        }
        return nil
    }

    private static func locationAfterLineBreak(in text: NSString, at index: Int, upperBound: Int) -> Int? {
        let character = text.character(at: index)
        if character == 10 { return index + 1 }
        if character == 13 {
            if index + 1 < upperBound, text.character(at: index + 1) == 10 {
                return index + 2
            }
            return index + 1
        }
        return nil
    }

    private static func composedCharacterBoundary(in text: NSString, proposed: Int, from start: Int, upperBound: Int) -> Int {
        let location = min(max(proposed, start + 1), upperBound)
        if location >= upperBound { return upperBound }

        let range = text.rangeOfComposedCharacterSequence(at: location)
        if range.location <= start {
            return min(location + 1, upperBound)
        }
        return range.location
    }

    private static func trimmedRange(in text: NSString, range: NSRange) -> NSRange {
        var start = range.location
        var end = range.upperBound

        while start < end, isTrimCharacter(text.character(at: start)) {
            start += 1
        }
        while end > start, isTrimCharacter(text.character(at: end - 1)) {
            end -= 1
        }
        return NSRange(location: start, length: end - start)
    }

    private static func isTrimCharacter(_ character: unichar) -> Bool {
        switch character {
        case 9, 32, 0x3000, 0xFEFF:
            return true
        default:
            return false
        }
    }
}

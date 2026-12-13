import Foundation

/* 此解析功能对编译优化非常敏感，真实性能请使用release测试，可能会相差几十倍 */
enum ChineseNovelChapterParser {
    struct ChapterDescriptor: Sendable, Equatable {
        let title: String?
        let location: Int
        let length: Int

        var range: NSRange {
            NSRange(location: location, length: length)
        }
    }

    private enum MarkerKind: Sendable {
        case chapter
        case volume
        case special
    }

    private struct Marker {
        let location: Int
        let length: Int
        // 64-bit FNV-1a of the title's UTF-16 units. Catalog detection compares these instead of
        // Strings, so no String is created or hashed for markers that end up being dropped.
        let hash: UInt64
        let kind: MarkerKind

        var upperBound: Int { location + length }
    }

    private enum UTF16Source {
        case direct(UnsafeBufferPointer<unichar>)
        case chunked(NSString)
    }

    private static let targetChapterLength = 10000
    private static let maxChapterLength = 18000
    private static let splitSearchWindow = 2000
    private static let catalogDistance = 120
    // TitleMatcher tracks positions in a UInt64 bitmask, so this must stay below 64.
    private static let maxTitleLength = 48
    private static let maxDecoratedTitleLength = 63
    private static let chunkCapacity = 65536

    // MARK: - Title grammar
    //
    // Pass 1 (after trimming whitespace and optional outer decorations/wrapper brackets):
    //   numbered: (正文卷?\s*)? ( (第\s*N+\s*[卷部集]\s*)? (第\s*)? N+\s*[章节節回篇话話幕折辑輯]
    //                            | 第\s*N+\s*[卷部集] )
    //                           (\s*SEP\s*|\s+)? TAIL
    //   special:  (正文卷?\s*)? ( 序章|序言|...|番外(篇|卷)?(\s*N+)? ) (\s*SEP\s*|\s+)? TAIL
    //   english:  (正文卷?\s*)? ( Chapter\s*N+ | Ch\.?\s*N+ | Prologue|Epilogue|Interlude(\s+N+)? )
    //                           (\s*SEP\s*|\s+)? TAIL
    //
    // Pass 2 fallback (only when Pass 1 yields no or extremely sparse markers):
    //   numeric:  0*\d{1,5}(\s*SEP\s*|\s+)TAIL  |  [（(\[【]\d{1,5}[）)\]】](\s*SEP\s*|\s*)TAIL
    //   cn-list:  [一二三四五六七八九十百千]{1,6}[、.．：:]\s*TAIL

    private static let chineseNumerals = "零〇一二两三四五六七八九十百千万亿壹贰叁肆伍陆柒捌玖拾佰仟萬億"
    private static let pass2ChineseNumerals = "一二三四五六七八九十百千"
    private static let separators = ":：、.．·-—－"
    private static let tailPunctuation = "《》“”‘’\"'()（）【】[]「」『』〈〉〔〕·,:：，；;。！？!?、.．-—－~～…/／+&_%#*"
    private static let decorationCharacters = "=*-—－~～#◆◇★☆●○·"
    private static let boundaryOpenBrackets = "([（【「『《“‘"

    private static let specialTitleWords = [
        "序章", "序言", "序幕", "前言", "前传", "前傳",
        "楔子", "引子",
        "尾声", "尾聲", "后记", "後記", "后传", "後傳",
        "终章", "終章", "终幕", "終幕", "大结局", "大結局",
        "作品相关", "作品相關", "上架感言", "完本感言", "感言",
        "卷首语", "卷首語", "外传", "外傳", "间章", "間章", "幕间", "幕間",
    ]
    private static let allSpecialHeads = specialTitleWords + ["番外"]

    private static let diUnit: unichar = 0x7B2C // 第
    private static let zhengUnit: unichar = 0x6B63 // 正
    private static let wenUnit: unichar = 0x6587 // 文
    private static let juanUnit: unichar = 0x5377 // 卷
    private static let commaUnit: unichar = 0xFF0C // ，
    private static let periodUnit: unichar = 0x3002 // 。
    private static let ideographicPauseUnit: unichar = 0x3001 // 、
    private static let zwspUnit: unichar = 0x200B

    // MARK: - Character classes

    private enum Flag {
        static let number: UInt8 = 1 << 0        // 0-9, ０-９, Chinese numerals
        static let chapterUnit: UInt8 = 1 << 1   // 章节節回篇话話幕折辑輯
        static let volumeUnit: UInt8 = 1 << 2    // 卷部集
        static let whitespace: UInt8 = 1 << 3    // ICU whitespace + U+200B
        static let specialHead: UInt8 = 1 << 4   // first character of a special title
        static let tail: UInt8 = 1 << 5          // character class allowed in TAIL
        static let separator: UInt8 = 1 << 6     // SEP
        static let boundary: UInt8 = 1 << 7      // regexSpace | separator | opening brackets

        static let anyUnit: UInt8 = chapterUnit | volumeUnit
    }

    // 64 KB flag table + 8 KB start-character bitset fit comfortably inside L1/L2 cache.
    private struct CharacterTables: @unchecked Sendable {
        let flags: UnsafePointer<UInt8>
        let startBitset: UnsafePointer<UInt64>
    }

    private struct SendableRegex: @unchecked Sendable {
        let regex: NSRegularExpression
    }

    private static let tables: CharacterTables = {
        let table = UnsafeMutablePointer<UInt8>.allocate(capacity: 0x10000)
        table.initialize(repeating: 0, count: 0x10000)

        let bitset = UnsafeMutablePointer<UInt64>.allocate(capacity: 1024)
        bitset.initialize(repeating: 0, count: 1024)

        func markRange(_ range: ClosedRange<Int>, _ flags: UInt8) {
            for unit in range { table[unit] |= flags }
        }
        func markCharacters(_ characters: String, _ flags: UInt8) {
            for unit in characters.utf16 { table[Int(unit)] |= flags }
        }
        func markStartUnit(_ unit: Int) {
            bitset[unit >> 6] |= 1 << (unit & 63)
        }
        func markStartCharacters(_ characters: String) {
            for unit in characters.utf16 { markStartUnit(Int(unit)) }
        }

        markRange(0x30...0x39, Flag.number | Flag.tail)
        markRange(0xFF10...0xFF19, Flag.number | Flag.tail)
        markCharacters(chineseNumerals, Flag.number)
        markCharacters("章节節回篇话話幕折辑輯", Flag.chapterUnit)
        markCharacters("卷部集", Flag.volumeUnit)

        // ICU \s, also valid inside TAIL and boundary.
        for unit in [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000] {
            table[unit] |= Flag.whitespace | Flag.tail | Flag.boundary
        }
        markRange(0x2000...0x200A, Flag.whitespace | Flag.tail | Flag.boundary)
        // Trimmed by whitespacesAndNewlines but not matched by \s.
        table[Int(zwspUnit)] |= Flag.whitespace

        // \p{Han} inside the BMP (supplementary planes are handled in TitleMatcher).
        let hanRanges: [ClosedRange<Int>] = [
            0x2E80...0x2E99, 0x2E9B...0x2EF3, 0x2F00...0x2FD5, 0x3005...0x3005, 0x3007...0x3007,
            0x3021...0x3029, 0x3038...0x303B, 0x3400...0x4DBF, 0x4E00...0x9FFF,
            0xF900...0xFA6D, 0xFA70...0xFAD9,
        ]
        for range in hanRanges { markRange(range, Flag.tail) }
        markRange(0x41...0x5A, Flag.tail)
        markRange(0x61...0x7A, Flag.tail)
        markRange(0xFF21...0xFF3A, Flag.tail)
        markRange(0xFF41...0xFF5A, Flag.tail)
        markCharacters(tailPunctuation, Flag.tail)
        markCharacters(separators, Flag.separator | Flag.tail | Flag.boundary)
        markCharacters(boundaryOpenBrackets, Flag.boundary)

        for word in allSpecialHeads {
            if let head = word.utf16.first { table[Int(head)] |= Flag.specialHead }
        }

        for unit in 0..<0x10000 where table[unit] & (Flag.number | Flag.whitespace | Flag.specialHead) != 0 {
            markStartUnit(unit)
        }
        markStartUnit(Int(diUnit))
        markStartUnit(Int(zhengUnit))
        markStartCharacters(decorationCharacters)
        markStartCharacters("【《[「『(（CcPpEeIi")

        return CharacterTables(flags: UnsafePointer(table), startBitset: UnsafePointer(bitset))
    }()

    @inline(__always)
    private static func isRegexSpace(_ unit: unichar, _ flags: UInt8) -> Bool {
        (flags & Flag.whitespace != 0) && unit != zwspUnit
    }

    @inline(__always)
    private static func isStartUnit(_ unit: unichar, startBitset: UnsafePointer<UInt64>) -> Bool {
        (startBitset[Int(unit) >> 6] & (1 << (Int(unit) & 63))) != 0
    }

    @inline(__always)
    private static func isDecorationUnit(_ unit: unichar) -> Bool {
        switch unit {
        case 0x3D, 0x2A, 0x2D, 0x2014, 0xFF0D, 0x7E, 0xFF5E, 0x23,
             0x25C6, 0x25C7, 0x2605, 0x2606, 0x25CF, 0x25CB, 0xB7:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private static func matchingCloseBracket(for open: unichar) -> unichar? {
        switch open {
        case 0x3010: return 0x3011 // 【】
        case 0x300A: return 0x300B // 《》
        case 0x005B: return 0x005D // []
        case 0x300C: return 0x300D // 「」
        case 0x300E: return 0x300F // 『』
        case 0x0028: return 0x0029 // ()
        case 0xFF08: return 0xFF09 // （）
        default: return nil
        }
    }

    // First two UTF-16 units of all special title heads, packed into UInt32 for zero-hash switch matching.
    @inline(__always)
    private static func packPair(_ first: unichar, _ second: unichar) -> UInt32 {
        UInt32(first) << 16 | UInt32(second)
    }

    private static let pairXuZhang = packPair(0x5E8F, 0x7AE0)      // 序章
    private static let pairXuYan = packPair(0x5E8F, 0x8A00)        // 序言
    private static let pairXuMu = packPair(0x5E8F, 0x5E55)         // 序幕
    private static let pairQianYan = packPair(0x524D, 0x8A00)      // 前言
    private static let pairQianZhuanS = packPair(0x524D, 0x4F20)   // 前传
    private static let pairQianZhuanT = packPair(0x524D, 0x50B3)   // 前傳
    private static let pairXieZi = packPair(0x6954, 0x5B50)        // 楔子
    private static let pairYinZi = packPair(0x5F15, 0x5B50)        // 引子
    private static let pairWeiShengS = packPair(0x5C3E, 0x58F0)    // 尾声
    private static let pairWeiShengT = packPair(0x5C3E, 0x8072)    // 尾聲
    private static let pairHouJiS = packPair(0x540E, 0x8BB0)       // 后记
    private static let pairHouJiT = packPair(0x5F8C, 0x8A18)       // 後記
    private static let pairHouZhuanS = packPair(0x540E, 0x4F20)    // 后传
    private static let pairHouZhuanT = packPair(0x5F8C, 0x50B3)    // 後傳
    private static let pairZhongZhangS = packPair(0x7EC8, 0x7AE0)  // 终章
    private static let pairZhongZhangT = packPair(0x7D42, 0x7AE0)  // 終章
    private static let pairZhongMuS = packPair(0x7EC8, 0x5E55)     // 终幕
    private static let pairZhongMuT = packPair(0x7D42, 0x5E55)     // 終幕
    private static let pairDaJieJuS = packPair(0x5927, 0x7ED3)     // 大结(局)
    private static let pairDaJieJuT = packPair(0x5927, 0x7D50)     // 大結(局)
    private static let pairZuoPin = packPair(0x4F5C, 0x54C1)       // 作品(相关/相關)
    private static let pairShangJia = packPair(0x4E0A, 0x67B6)     // 上架(感言)
    private static let pairWanBen = packPair(0x5B8C, 0x672C)       // 完本(感言)
    private static let pairGanYan = packPair(0x611F, 0x8A00)       // 感言
    private static let pairJuanShou = packPair(0x5377, 0x9996)     // 卷首(语/語)
    private static let pairWaiZhuanS = packPair(0x5916, 0x4F20)    // 外传
    private static let pairWaiZhuanT = packPair(0x5916, 0x50B3)    // 外傳
    private static let pairJianZhangS = packPair(0x95F4, 0x7AE0)   // 间章
    private static let pairJianZhangT = packPair(0x9593, 0x7AE0)   // 間章
    private static let pairMuJianS = packPair(0x5E55, 0x95F4)      // 幕间
    private static let pairMuJianT = packPair(0x5E55, 0x9593)      // 幕間
    private static let pairFanWai = packPair(0x756A, 0x5916)       // 番外

    private static func matchesSpecialStartPair(_ first: unichar, _ second: unichar) -> Bool {
        switch packPair(first, second) {
        case pairXuZhang, pairXuYan, pairXuMu,
             pairQianYan, pairQianZhuanS, pairQianZhuanT,
             pairXieZi, pairYinZi,
             pairWeiShengS, pairWeiShengT,
             pairHouJiS, pairHouJiT, pairHouZhuanS, pairHouZhuanT,
             pairZhongZhangS, pairZhongZhangT, pairZhongMuS, pairZhongMuT,
             pairDaJieJuS, pairDaJieJuT,
             pairZuoPin, pairShangJia, pairWanBen, pairGanYan, pairJuanShou,
             pairWaiZhuanS, pairWaiZhuanT,
             pairJianZhangS, pairJianZhangT,
             pairMuJianS, pairMuJianT,
             pairFanWai:
            return true
        default:
            return false
        }
    }

    // MARK: - Entry points

    @MainActor
    static func parse(text: NSString) -> [ChapterModel] {
        let descriptors = parseDescriptors(text: text)
        return descriptors.enumerated().map { idx, descriptor in
            ChapterModel(idx: idx, title: descriptor.title, sourceText: text, range: descriptor.range)
        }
    }

    static func parseDescriptors(text: NSString, forceChunked: Bool = false) -> [ChapterDescriptor] {
        let length = text.length
        guard length > 0 else { return [] }

        return withUTF16Source(of: text, length: length, forceChunked: forceChunked) { source in
            let pass1Raw = collectMarkers(in: source, textLength: length, pass2: false)
            var (markers, removedCatalogBeforeFirst) = removeCatalogMarkers(from: pass1Raw, textLength: length)

            if markers.isEmpty || (length > 50_000 && length / markers.count > 40_000) {
                let pass2Raw = collectMarkers(in: source, textLength: length, pass2: true)
                let (pass2Markers, pass2RemovedCatalog) = removeCatalogMarkers(from: pass2Raw, textLength: length)
                if pass2Markers.count >= 2,
                   pass2Markers.count > markers.count,
                   length / pass2Markers.count >= 200 {
                    markers = pass2Markers
                    removedCatalogBeforeFirst = pass2RemovedCatalog
                }
            }

            var builder = DescriptorBuilder(text: text, source: source, textLength: length)
            builder.build(from: markers, removedCatalogBeforeFirst: removedCatalogBeforeFirst)
            return builder.descriptors
        }
    }

    private static func withUTF16Source<Result>(
        of text: NSString,
        length: Int,
        forceChunked: Bool,
        _ body: (UTF16Source) -> Result
    ) -> Result {
        #if canImport(Darwin)
        if !forceChunked, let pointer = CFStringGetCharactersPtr(text as CFString) {
            return withExtendedLifetime(text) {
                body(.direct(UnsafeBufferPointer(start: pointer, count: length)))
            }
        }
        #endif

        return body(.chunked(text))
    }

    // MARK: - Line scanning (block-level SIMD + chunked fallback)

    @inline(__always)
    private static func scanLines(
        in source: UTF16Source,
        textLength: Int,
        limit: Int? = nil,
        body: (_ base: UnsafePointer<unichar>, _ start: Int, _ end: Int, _ globalOffset: Int) -> Bool
    ) {
        let effectiveLength = min(textLength, limit ?? textLength)
        guard effectiveLength > 0 else { return }

        switch source {
        case .direct(let units):
            guard let base = units.baseAddress else { return }
            _ = scanBuffer(base, count: effectiveLength, globalOffset: 0, emitTrailingLine: true, body: body)

        case .chunked(let text):
            let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: chunkCapacity)
            defer { buffer.deallocate() }

            var globalCursor = 0
            while globalCursor < effectiveLength {
                let readCount = min(chunkCapacity, effectiveLength - globalCursor)
                text.getCharacters(buffer, range: NSRange(location: globalCursor, length: readCount))
                let isEOF = (globalCursor + readCount == effectiveLength)
                var stoppedEarly = false
                let consumed = scanBuffer(
                    buffer,
                    count: readCount,
                    globalOffset: globalCursor,
                    emitTrailingLine: isEOF
                ) { lineBase, lineStart, lineEnd, offset in
                    let shouldContinue = body(lineBase, lineStart, lineEnd, offset)
                    if !shouldContinue { stoppedEarly = true }
                    return shouldContinue
                }
                if stoppedEarly || isEOF { break }

                if consumed > 0 {
                    if consumed == readCount,
                       buffer[readCount - 1] == 0x0D,
                       globalCursor + readCount < effectiveLength,
                       text.character(at: globalCursor + readCount) == 0x0A {
                        globalCursor += readCount + 1
                    } else {
                        globalCursor += consumed
                    }
                } else {
                    globalCursor = skipLongLine(
                        in: text,
                        from: globalCursor + readCount,
                        limit: effectiveLength,
                        buffer: buffer
                    )
                }
            }
        }
    }

    private static func skipLongLine(
        in text: NSString,
        from start: Int,
        limit: Int,
        buffer: UnsafeMutablePointer<unichar>
    ) -> Int {
        var cursor = start
        while cursor < limit {
            let readCount = min(chunkCapacity, limit - cursor)
            text.getCharacters(buffer, range: NSRange(location: cursor, length: readCount))
            if let breakIndex = findFirstLineBreak(buffer, count: readCount) {
                if buffer[breakIndex] == 0x0D {
                    if breakIndex + 1 < readCount {
                        return cursor + breakIndex + (buffer[breakIndex + 1] == 0x0A ? 2 : 1)
                    }
                    if cursor + readCount < limit, text.character(at: cursor + readCount) == 0x0A {
                        return cursor + breakIndex + 2
                    }
                }
                return cursor + breakIndex + 1
            }
            cursor += readCount
        }
        return limit
    }

    private static func findFirstLineBreak(_ base: UnsafePointer<unichar>, count: Int) -> Int? {
        var i = 0
        let raw = UnsafeRawPointer(base)
        let one = SIMD8<UInt16>(repeating: 1)
        let skipMask = SIMD8<UInt16>(repeating: 0xDF50)
        let lf = SIMD8<UInt16>(repeating: 0x0A)
        let cr = SIMD8<UInt16>(repeating: 0x0D)
        let nel = SIMD8<UInt16>(repeating: 0x85)
        let mask2028 = SIMD8<UInt16>(repeating: 0xFFFE)
        let val2028 = SIMD8<UInt16>(repeating: 0x2028)
        let laneBits = SIMD8<UInt16>(1, 2, 4, 8, 16, 32, 64, 128)
        let zero = SIMD8<UInt16>.zero

        while i + 8 <= count {
            let v = raw.loadUnaligned(fromByteOffset: i * 2, as: SIMD8<UInt16>.self)
            let f = (v &- one) & skipMask
            if f.min() == 0 {
                let p = (v & mask2028) .== val2028
                let hit = (v .== lf) .| (v .== cr) .| (v .== nel) .| p
                let mask = zero.replacing(with: laneBits, where: hit).wrappedSum()
                if mask != 0 {
                    return i + mask.trailingZeroBitCount
                }
            }
            i += 8
        }
        while i < count {
            if isLineBreak(base[i]) { return i }
            i += 1
        }
        return nil
    }

    // Scans `count` UTF-16 units in 16-unit SIMD steps, invoking `body` for each line.
    // Returns the start index of the unconsumed trailing line (or `count` if emitted/complete).
    @inline(__always)
    private static func scanBuffer(
        _ base: UnsafePointer<unichar>,
        count: Int,
        globalOffset: Int,
        emitTrailingLine: Bool,
        body: (_ base: UnsafePointer<unichar>, _ start: Int, _ end: Int, _ globalOffset: Int) -> Bool
    ) -> Int {
        var lineStart = 0
        var i = 0
        let raw = UnsafeRawPointer(base)
        let one = SIMD8<UInt16>(repeating: 1)
        let skipMask = SIMD8<UInt16>(repeating: 0xDF50)
        let lf = SIMD8<UInt16>(repeating: 0x0A)
        let cr = SIMD8<UInt16>(repeating: 0x0D)
        let nel = SIMD8<UInt16>(repeating: 0x85)
        let mask2028 = SIMD8<UInt16>(repeating: 0xFFFE)
        let val2028 = SIMD8<UInt16>(repeating: 0x2028)
        let laneBits = SIMD8<UInt16>(1, 2, 4, 8, 16, 32, 64, 128)
        let zero = SIMD8<UInt16>.zero

        while i + 16 <= count {
            let v0 = raw.loadUnaligned(fromByteOffset: i * 2, as: SIMD8<UInt16>.self)
            let v1 = raw.loadUnaligned(fromByteOffset: i * 2 + 16, as: SIMD8<UInt16>.self)
            let f0 = (v0 &- one) & skipMask
            let f1 = (v1 &- one) & skipMask
            if pointwiseMin(f0, f1).min() == 0 {
                let p0 = (v0 & mask2028) .== val2028
                let p1 = (v1 & mask2028) .== val2028
                let hit0 = (v0 .== lf) .| (v0 .== cr) .| (v0 .== nel) .| p0
                let hit1 = (v1 .== lf) .| (v1 .== cr) .| (v1 .== nel) .| p1
                let m0 = UInt32(zero.replacing(with: laneBits, where: hit0).wrappedSum())
                let m1 = UInt32(zero.replacing(with: laneBits, where: hit1).wrappedSum())
                var mask = m0 | (m1 << 8)
                while mask != 0 {
                    let bitIndex = mask.trailingZeroBitCount
                    mask &= mask - 1
                    let lineEnd = i + bitIndex
                    if lineEnd < lineStart { continue }
                    let shouldContinue = body(base, lineStart, lineEnd, globalOffset)
                    if base[lineEnd] == 0x0D && lineEnd + 1 < count && base[lineEnd + 1] == 0x0A {
                        lineStart = lineEnd + 2
                    } else {
                        lineStart = lineEnd + 1
                    }
                    if !shouldContinue { return lineStart }
                }
            }
            i += 16
        }

        while i < count {
            let ch = base[i]
            if isLineBreak(ch), i >= lineStart {
                let shouldContinue = body(base, lineStart, i, globalOffset)
                if ch == 0x0D && i + 1 < count && base[i + 1] == 0x0A {
                    lineStart = i + 2
                } else {
                    lineStart = i + 1
                }
                if !shouldContinue { return lineStart }
            }
            i += 1
        }

        if emitTrailingLine && lineStart < count {
            _ = body(base, lineStart, count, globalOffset)
            lineStart = count
        }
        return lineStart
    }

    @inline(__always)
    private static func isLineBreak(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D || character == 0x85 || (character & 0xFFFE) == 0x2028
    }

    // MARK: - Marker collection

    private static func collectMarkers(in source: UTF16Source, textLength: Int, pass2: Bool) -> [Marker] {
        let table = tables.flags
        let startBitset = tables.startBitset
        var markers: [Marker] = []

        scanLines(in: source, textLength: textLength) { base, lineStart, lineEnd, globalOffset in
            var start = lineStart
            while start < lineEnd, isTrimCharacter(base[start]) { start += 1 }
            guard start < lineEnd, isStartUnit(base[start], startBitset: startBitset) else { return true }

            var end = lineEnd
            while end > start, isTrimCharacter(base[end - 1]) { end -= 1 }
            let rawLength = end - start
            guard rawLength <= maxDecoratedTitleLength else { return true }

            if pass2 {
                if isPass2ChapterTitle(base, start: start, end: end, table: table) {
                    markers.append(Marker(location: globalOffset + start,
                                          length: rawLength,
                                          hash: hashUnits(base + start, rawLength),
                                          kind: .chapter))
                }
            } else if let kind = classifyPass1Title(base, start: start, end: end, table: table) {
                markers.append(Marker(location: globalOffset + start,
                                      length: rawLength,
                                      hash: hashUnits(base + start, rawLength),
                                      kind: kind))
            }
            return true
        }

        return markers
    }

    private static func hashUnits(_ base: UnsafePointer<unichar>, _ count: Int) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for i in 0..<count {
            hash = (hash ^ UInt64(base[i])) &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    private static func stripDecorationsAndWrappers(
        _ base: UnsafePointer<unichar>,
        start: Int,
        end: Int,
        table: UnsafePointer<UInt8>
    ) -> (start: Int, end: Int, wasDecorated: Bool) {
        var s = start
        var e = end
        var wasDecorated = false

        while s < e, table[Int(base[s])] & Flag.whitespace != 0 { s += 1 }
        while e > s, table[Int(base[e - 1])] & Flag.whitespace != 0 { e -= 1 }

        while s < e {
            var changed = false

            var strippedLeadingDeco = false
            while s < e, isDecorationUnit(base[s]) {
                s += 1
                strippedLeadingDeco = true
                wasDecorated = true
                changed = true
            }
            if strippedLeadingDeco, s < e, base[s] == ideographicPauseUnit {
                s += 1
            }
            while e > s, isDecorationUnit(base[e - 1]) {
                e -= 1
                wasDecorated = true
                changed = true
            }

            if changed {
                while s < e, table[Int(base[s])] & Flag.whitespace != 0 { s += 1 }
                while e > s, table[Int(base[e - 1])] & Flag.whitespace != 0 { e -= 1 }
            }

            if e - s >= 2, let expectedClose = matchingCloseBracket(for: base[s]), base[e - 1] == expectedClose {
                s += 1
                e -= 1
                wasDecorated = true
                changed = true
                while s < e, table[Int(base[s])] & Flag.whitespace != 0 { s += 1 }
                while e > s, table[Int(base[e - 1])] & Flag.whitespace != 0 { e -= 1 }
            }

            if !changed { break }
        }

        return (s, e, wasDecorated)
    }

    // Necessary condition for Pass 1 title grammar.
    private static func mayBePass1Title(
        _ base: UnsafePointer<unichar>,
        start: Int,
        end: Int,
        table: UnsafePointer<UInt8>
    ) -> Bool {
        var i = start

        // (?:正文卷?\s*)?
        if end - i >= 2, base[i] == zhengUnit, base[i + 1] == wenUnit {
            i += 2
            if i < end, base[i] == juanUnit { i += 1 }
            while i < end, table[Int(base[i])] & Flag.whitespace != 0 { i += 1 }
        }
        guard i < end else { return false }

        let first = base[i]
        // Special titles: 序章, 前言, 番外 ...
        if table[Int(first)] & Flag.specialHead != 0,
           end - i >= 2,
           matchesSpecialStartPair(first, base[i + 1]) {
            return true
        }

        // English titles: Chapter, Ch, Prologue, Epilogue, Interlude
        if first < 0x80 {
            let lower = first | 0x20
            if end - i >= 2, (lower == 0x63 || lower == 0x70 || lower == 0x65 || lower == 0x69) {
                let secondLower = base[i + 1] | 0x20
                switch (lower, secondLower) {
                case (0x63, 0x68), (0x70, 0x72), (0x65, 0x70), (0x69, 0x6E):
                    return true
                default:
                    break
                }
            }
            if table[Int(first)] & Flag.number == 0 {
                return false
            }
        }

        // Numbered titles: 第一章, 12章, 第二卷 第三章, ...
        var sawNumber = false
        while i < end {
            let ch = base[i]
            let flags = table[Int(ch)]
            if flags & Flag.number != 0 {
                sawNumber = true
            } else if ch != diUnit && (flags & Flag.whitespace == 0) {
                break
            }
            i += 1
        }
        guard sawNumber, i < end else { return false }
        return table[Int(base[i])] & Flag.anyUnit != 0
    }

    private static func classifyPass1Title(
        _ base: UnsafePointer<unichar>,
        start: Int,
        end: Int,
        table: UnsafePointer<UInt8>
    ) -> MarkerKind? {
        let rawLength = end - start
        let (s, e, wasDecorated) = stripDecorationsAndWrappers(base, start: start, end: end, table: table)
        guard s < e, (e - s) <= maxTitleLength, (wasDecorated || rawLength <= maxTitleLength) else { return nil }
        // Reject prose sentences ending with a Chinese period.
        guard base[e - 1] != periodUnit else { return nil }
        guard mayBePass1Title(base, start: s, end: e, table: table) else { return nil }

        let matcher = TitleMatcher(units: UnsafeBufferPointer(start: base + s, count: e - s), table: table)
        return matcher.matchKind()
    }

    private static func isPass2ChapterTitle(
        _ base: UnsafePointer<unichar>,
        start: Int,
        end: Int,
        table: UnsafePointer<UInt8>
    ) -> Bool {
        let rawLength = end - start
        let (s, e, wasDecorated) = stripDecorationsAndWrappers(base, start: start, end: end, table: table)
        guard s < e, (e - s) <= maxTitleLength, (wasDecorated || rawLength <= maxTitleLength) else { return false }
        guard base[e - 1] != periodUnit else { return false }

        let units = UnsafeBufferPointer(start: base + s, count: e - s)
        return TitleMatcher.matchesPass2ListTitle(units: units, table: table)
    }

    // MARK: - Title matcher

    private struct TitleMatcher {
        static let tailLimit = 36
        static let prefixWord = Array("正文".utf16)
        static let fanwaiWord = Array("番外".utf16)
        static let fanwaiSuffixes = Array("篇卷".utf16)
        static let specialWords = ChineseNovelChapterParser.specialTitleWords.map { Array($0.utf16) }

        static let chapterWord = Array("chapter".utf16)
        static let chWord = Array("ch".utf16)
        static let prologueWord = Array("prologue".utf16)
        static let epilogueWord = Array("epilogue".utf16)
        static let interludeWord = Array("interlude".utf16)
        static let pass2CnNumerals = Array(ChineseNovelChapterParser.pass2ChineseNumerals.utf16)

        let units: UnsafeBufferPointer<unichar>
        let table: UnsafePointer<UInt8>

        func matchKind() -> MarkerKind? {
            guard !units.isEmpty, units.count < 64 else { return nil }

            // (?:正文卷?\s*)?
            let origin: UInt64 = 1
            let zhengwen = word(origin, Self.prefixWord)
            let zhengwenJuan = zhengwen | step(zhengwen, where: { $0 == juanUnit })
            let prefixed = origin | starRegexSpace(zhengwenJuan)

            let (diChapterEnds, bareChapterEnds, volumeEnds) = numberedHeadEnds(from: prefixed)
            let requiredBoundaryChapters = bareChapterEnds
            let specialEnds = hasAnySpecialHead(at: prefixed) ? specialHeadEnds(from: prefixed) : 0
            let (engChapterEnds, engSpecialEnds) = englishHeadEnds(from: prefixed)

            // Evaluate in priority order: chapter > volume > special.
            // Chapter heads with explicit 第 or volume prefix:
            if matchEnds(diChapterEnds, requireBoundary: false) {
                return .chapter
            }
            if matchEnds(requiredBoundaryChapters | engChapterEnds, requireBoundary: true) {
                return .chapter
            }
            if matchEnds(volumeEnds, requireBoundary: true) {
                return .volume
            }
            if matchEnds(specialEnds | engSpecialEnds, requireBoundary: true) {
                return .special
            }
            return nil
        }

        private func matchEnds(_ ends: UInt64, requireBoundary: Bool) -> Bool {
            var pending = ends
            while pending != 0 {
                let position = pending.trailingZeroBitCount
                pending &= pending - 1
                let atBoundary = isBoundary(at: position)
                if requireBoundary && !atBoundary { continue }
                if suffixMatches(from: position, allowCommaAndPeriod: atBoundary) {
                    return true
                }
            }
            return false
        }

        @inline(__always)
        private func isBoundary(at position: Int) -> Bool {
            position == units.count || has(Flag.boundary, units[position])
        }

        private func hasAnySpecialHead(at set: UInt64) -> Bool {
            var pending = set & (bit(units.count) - 1)
            while pending != 0 {
                let i = pending.trailingZeroBitCount
                pending &= pending - 1
                if has(Flag.specialHead, units[i]) { return true }
            }
            return false
        }

        // Positions after the head of a numbered title.
        private func numberedHeadEnds(from prefixed: UInt64) -> (diChapters: UInt64, bareChapters: UInt64, volumes: UInt64) {
            // 第\s*N+\s*[卷部集]
            let diAfterPrefixed = step(prefixed, where: { $0 == diUnit })
            let volumeNumber = plus(starRegexSpace(diAfterPrefixed), Flag.number)
            let volumeEnd = step(starRegexSpace(volumeNumber), Flag.volumeUnit)
            let afterVolume = starRegexSpace(volumeEnd)

            // (?:第\s*)?  -- starts that have a 第 or a volume before the chapter number
            let afterDi = starRegexSpace(step(prefixed | afterVolume, where: { $0 == diUnit }))
            let chapterStarts = afterDi | afterVolume

            func chapterEnds(_ starts: UInt64) -> UInt64 {
                step(starRegexSpace(plus(starts, Flag.number)), Flag.chapterUnit)
            }

            return (chapterEnds(chapterStarts), chapterEnds(prefixed), volumeEnd)
        }

        // Positions after the head of a special title.
        private func specialHeadEnds(from prefixed: UInt64) -> UInt64 {
            var ends: UInt64 = 0
            for text in Self.specialWords { ends |= word(prefixed, text) }

            // 番外(?:篇|卷)?(?:\s*N+)?
            let fanwai = word(prefixed, Self.fanwaiWord)
            let withSuffix = fanwai | step(fanwai, where: { Self.fanwaiSuffixes.contains($0) })
            let withNumber = plus(starRegexSpace(withSuffix), Flag.number)
            return ends | withSuffix | withNumber
        }

        // Positions after English chapter / section heads.
        private func englishHeadEnds(from prefixed: UInt64) -> (chapters: UInt64, specials: UInt64) {
            var chapterEnds: UInt64 = 0
            var specialEnds: UInt64 = 0
            var pending = prefixed & (bit(units.count) - 1)

            while pending != 0 {
                let startPos = pending.trailingZeroBitCount
                pending &= pending - 1
                let ch = units[startPos]
                guard ch < 0x80 else { continue }
                let lower = ch | 0x20

                if lower == 0x63 { // 'c' -> chapter or ch
                    if let afterWord = matchASCIIWord(Self.chapterWord, at: startPos) {
                        if let numEnd = matchEnglishNumber(from: afterWord, allowRomanWithoutSeparator: false) {
                            chapterEnds |= bit(numEnd)
                        }
                    } else if let afterWord = matchASCIIWord(Self.chWord, at: startPos) {
                        var pos = afterWord
                        var hasDot = false
                        if pos < units.count, units[pos] == 0x2E { // '.'
                            pos += 1
                            hasDot = true
                        }
                        if let numEnd = matchEnglishNumber(from: pos, allowRomanWithoutSeparator: hasDot) {
                            chapterEnds |= bit(numEnd)
                        }
                    }
                } else if lower == 0x70, let afterWord = matchASCIIWord(Self.prologueWord, at: startPos) {
                    specialEnds |= bit(afterWord)
                    if let numEnd = matchEnglishOptionalTrailingNumber(from: afterWord) {
                        specialEnds |= bit(numEnd)
                    }
                } else if lower == 0x65, let afterWord = matchASCIIWord(Self.epilogueWord, at: startPos) {
                    specialEnds |= bit(afterWord)
                    if let numEnd = matchEnglishOptionalTrailingNumber(from: afterWord) {
                        specialEnds |= bit(numEnd)
                    }
                } else if lower == 0x69, let afterWord = matchASCIIWord(Self.interludeWord, at: startPos) {
                    specialEnds |= bit(afterWord)
                    if let numEnd = matchEnglishOptionalTrailingNumber(from: afterWord) {
                        specialEnds |= bit(numEnd)
                    }
                }
            }
            return (chapterEnds, specialEnds)
        }

        private func matchASCIIWord(_ lowerASCII: [unichar], at start: Int) -> Int? {
            guard start + lowerASCII.count <= units.count else { return nil }
            for idx in 0..<lowerASCII.count {
                let ch = units[start + idx]
                guard ch < 0x80, (ch | 0x20) == lowerASCII[idx] else { return nil }
            }
            return start + lowerASCII.count
        }

        private func matchEnglishNumber(from start: Int, allowRomanWithoutSeparator: Bool) -> Int? {
            var i = start
            var sawSpace = false
            while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) {
                sawSpace = true
                i += 1
            }
            guard i < units.count else { return nil }
            if isDigitUnit(units[i]) {
                while i < units.count, isDigitUnit(units[i]) { i += 1 }
                return i
            }
            if (sawSpace || allowRomanWithoutSeparator), isRomanNumeralUnit(units[i]) {
                while i < units.count, isRomanNumeralUnit(units[i]) { i += 1 }
                return i
            }
            return nil
        }

        private func matchEnglishOptionalTrailingNumber(from start: Int) -> Int? {
            var i = start
            var sawSpace = false
            while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) {
                sawSpace = true
                i += 1
            }
            guard sawSpace, i < units.count else { return nil }
            if isDigitUnit(units[i]) {
                while i < units.count, isDigitUnit(units[i]) { i += 1 }
                return i
            }
            if isRomanNumeralUnit(units[i]) {
                while i < units.count, isRomanNumeralUnit(units[i]) { i += 1 }
                return i
            }
            return nil
        }

        @inline(__always)
        private func isDigitUnit(_ unit: unichar) -> Bool {
            (unit >= 0x30 && unit <= 0x39) || (unit >= 0xFF10 && unit <= 0xFF19)
        }

        @inline(__always)
        private func isRomanNumeralUnit(_ unit: unichar) -> Bool {
            switch unit | 0x20 {
            case 0x69, 0x76, 0x78, 0x6C, 0x63, 0x64, 0x6D: // i v x l c d m
                return true
            default:
                return false
            }
        }

        // (?:\s*SEP\s*|\s+)? TAIL$  starting at `position`.
        private func suffixMatches(from position: Int, allowCommaAndPeriod: Bool) -> Bool {
            var i = position
            while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) { i += 1 }
            if i < units.count, has(Flag.separator, units[i]) {
                i += 1
                while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) { i += 1 }
            }

            return Self.tailMatches(units: units, from: i, table: table, allowCommaAndPeriod: allowCommaAndPeriod)
        }

        static func tailMatches(
            units: UnsafeBufferPointer<unichar>,
            from start: Int,
            table: UnsafePointer<UInt8>,
            allowCommaAndPeriod: Bool
        ) -> Bool {
            var i = start
            var codePoints = 0
            while i < units.count {
                let unit = units[i]
                if (0xD800...0xDBFF).contains(unit), i + 1 < units.count, (0xDC00...0xDFFF).contains(units[i + 1]) {
                    let high = UInt32(unit) - 0xD800
                    let low = UInt32(units[i + 1]) - 0xDC00
                    let scalar: UInt32 = 0x10000 + (high << 10) + low
                    guard isSupplementaryHan(scalar) else { return false }
                    i += 2
                } else {
                    if !allowCommaAndPeriod && (unit == commaUnit || unit == periodUnit) {
                        return false
                    }
                    guard table[Int(unit)] & Flag.tail != 0 else { return false }
                    i += 1
                }
                codePoints += 1
            }
            return codePoints <= tailLimit
        }

        // Pass 2 fallback: numeric or Chinese-numeral list titles.
        static func matchesPass2ListTitle(units: UnsafeBufferPointer<unichar>, table: UnsafePointer<UInt8>) -> Bool {
            guard !units.isEmpty else { return false }
            let first = units[0]

            // Bracketed digits: [（(\[【]\d{1,5}[）)\]】](\s*SEP\s*|\s*)TAIL
            if let closeBracket = matchingCloseBracket(for: first),
               first == 0xFF08 || first == 0x0028 || first == 0x005B || first == 0x3010 {
                var i = 1
                var digits = 0
                while i < units.count, isAsciiOrFullwidthDigit(units[i]), digits < 5 {
                    i += 1
                    digits += 1
                }
                guard digits >= 1, i < units.count, units[i] == closeBracket else { return false }
                i += 1
                while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) { i += 1 }
                if i < units.count, table[Int(units[i])] & Flag.separator != 0 {
                    i += 1
                    while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) { i += 1 }
                }
                return tailMatches(units: units, from: i, table: table, allowCommaAndPeriod: true)
            }

            // Unbracketed digits: 0*\d{1,5}(\s*SEP\s*|\s+)TAIL
            if isAsciiOrFullwidthDigit(first) {
                var i = 0
                while i < units.count, units[i] == 0x30 || units[i] == 0xFF10 { i += 1 }
                var significant = 0
                while i < units.count, isAsciiOrFullwidthDigit(units[i]), significant < 5 {
                    i += 1
                    significant += 1
                }
                // Reject > 5 significant digits (or >= 1 digit total)
                guard i > 0, i < units.count, !isAsciiOrFullwidthDigit(units[i]) else { return false }

                var sawSpace = false
                while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) {
                    sawSpace = true
                    i += 1
                }
                var sawSep = false
                if i < units.count, table[Int(units[i])] & Flag.separator != 0 {
                    sawSep = true
                    i += 1
                    while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) { i += 1 }
                }
                guard sawSep || sawSpace else { return false }
                return tailMatches(units: units, from: i, table: table, allowCommaAndPeriod: true)
            }

            // Chinese numeral list: [一二三四五六七八九十百千]{1,6}[、.．：:]\s*TAIL
            if pass2CnNumerals.contains(first) {
                var i = 0
                var len = 0
                while i < units.count, pass2CnNumerals.contains(units[i]), len < 6 {
                    i += 1
                    len += 1
                }
                guard i > 0, i < units.count, !pass2CnNumerals.contains(units[i]) else { return false }
                let sep = units[i]
                guard sep == 0x3001 || sep == 0x002E || sep == 0xFF0E || sep == 0xFF1A || sep == 0x003A else {
                    return false
                }
                i += 1
                while i < units.count, isRegexSpace(units[i], table[Int(units[i])]) { i += 1 }
                return tailMatches(units: units, from: i, table: table, allowCommaAndPeriod: true)
            }

            return false
        }

        @inline(__always)
        private static func isAsciiOrFullwidthDigit(_ unit: unichar) -> Bool {
            (unit >= 0x30 && unit <= 0x39) || (unit >= 0xFF10 && unit <= 0xFF19)
        }

        // Rare path: use the platform's ICU property so supplementary Han characters
        // follow the same Unicode version and exact ranges.
        private static let hanExpression = SendableRegex(
            regex: try! NSRegularExpression(pattern: #"\A\p{Han}\z"#)
        )

        private static func isSupplementaryHan(_ scalar: UInt32) -> Bool {
            guard let value = UnicodeScalar(scalar) else { return false }
            let text = String(value)
            return hanExpression.regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
        }

        // MARK: Position-set primitives

        private func bit(_ position: Int) -> UInt64 {
            1 << UInt64(position)
        }

        private func has(_ flags: UInt8, _ unit: unichar) -> Bool {
            table[Int(unit)] & flags != 0
        }

        private func starRegexSpace(_ set: UInt64) -> UInt64 {
            star(set, where: { isRegexSpace($0, table[Int($0)]) })
        }

        private func step(_ set: UInt64, where predicate: (unichar) -> Bool) -> UInt64 {
            var result: UInt64 = 0
            var pending = set & (bit(units.count) - 1)
            while pending != 0 {
                let i = pending.trailingZeroBitCount
                pending &= pending - 1
                if predicate(units[i]) { result |= bit(i + 1) }
            }
            return result
        }

        private func star(_ set: UInt64, where predicate: (unichar) -> Bool) -> UInt64 {
            var result = set
            let inputMask = bit(units.count) - 1
            var pending = set & inputMask
            while pending != 0 {
                let i = pending.trailingZeroBitCount
                pending &= pending - 1
                if predicate(units[i]) {
                    let next = bit(i + 1)
                    result |= next
                    pending |= next & inputMask
                }
            }
            return result
        }

        private func step(_ set: UInt64, _ flags: UInt8) -> UInt64 {
            step(set, where: { has(flags, $0) })
        }

        private func star(_ set: UInt64, _ flags: UInt8) -> UInt64 {
            star(set, where: { has(flags, $0) })
        }

        private func plus(_ set: UInt64, _ flags: UInt8) -> UInt64 {
            star(step(set, flags), flags)
        }

        private func word(_ set: UInt64, _ text: [unichar]) -> UInt64 {
            var current = set
            for unit in text {
                guard current != 0 else { return 0 }
                current = step(current, where: { $0 == unit })
            }
            return current
        }
    }

    // MARK: - Catalog filtering

    private static func removeCatalogMarkers(
        from markers: [Marker],
        textLength: Int
    ) -> (markers: [Marker], removedCatalogBeforeFirst: Bool) {
        guard markers.count >= 3 else { return (markers, false) }

        var kept: [Marker] = []
        kept.reserveCapacity(markers.count)
        var clusterStart = 0
        var clusterTitles = Set<UInt64>()
        clusterTitles.insert(markers[0].hash)
        var chapterCount = markers[0].kind == .chapter ? 1 : 0
        var removedCatalogBeforeFirst = false

        func closeCluster(at end: Int, endedByDuplicate: Bool) {
            let size = end - clusterStart + 1
            let isFrontCatalog = markers[clusterStart].location < min(80000, max(textLength / 4, 1))
            let isCatalog = size >= 8 || (size >= 3 && isFrontCatalog && (endedByDuplicate || chapterCount >= 2 || size >= 4))
            if isCatalog {
                if kept.isEmpty {
                    removedCatalogBeforeFirst = true
                }
            } else {
                kept.append(contentsOf: markers[clusterStart...end])
            }
        }

        for idx in 1..<markers.count {
            let distance = markers[idx].location - markers[idx - 1].upperBound
            let isDuplicate = clusterTitles.contains(markers[idx].hash)
            if distance > catalogDistance || isDuplicate {
                closeCluster(at: idx - 1, endedByDuplicate: isDuplicate)
                clusterStart = idx
                clusterTitles.removeAll(keepingCapacity: true)
                chapterCount = 0
            }
            clusterTitles.insert(markers[idx].hash)
            if markers[idx].kind == .chapter {
                chapterCount += 1
            }
        }
        closeCluster(at: markers.count - 1, endedByDuplicate: false)
        return (kept, removedCatalogBeforeFirst)
    }

    // MARK: - Chapter descriptor building

    private struct DescriptorBuilder {
        let text: NSString
        let source: UTF16Source
        let textLength: Int
        var descriptors: [ChapterDescriptor] = []

        mutating func build(from markers: [Marker], removedCatalogBeforeFirst: Bool) {
            guard let first = markers.first else {
                descriptors.reserveCapacity(textLength / ChineseNovelChapterParser.targetChapterLength + 1)
                appendSplitChapters(title: nil, location: 0, length: textLength)
                return
            }
            descriptors.reserveCapacity(markers.count + 1)

            var firstStart = first.location
            let prefixContainsCatalog = removedCatalogBeforeFirst ||
                (firstStart > 0 && containsStandaloneCatalogHeader(before: firstStart))

            if firstStart > 100, !prefixContainsCatalog {
                appendChapter(title: "序言", location: 0, length: firstStart)
            } else if !prefixContainsCatalog {
                firstStart = 0
            }

            let last = markers.count - 1
            for index in markers.indices {
                let marker = markers[index]
                let start = index == 0 ? firstStart : marker.location
                let end = index == last ? textLength : markers[index + 1].location
                appendChapter(title: makeTitle(marker), location: start, length: end - start)
            }
        }

        // Only treat a prefix as a catalog header if it contains a standalone short line (<= 16 units,
        // not ending in `。`) mentioning "目录" or "目錄", avoiding silent loss of prose chapters.
        private func containsStandaloneCatalogHeader(before limit: Int) -> Bool {
            let table = ChineseNovelChapterParser.tables.flags
            var found = false
            scanLines(in: source, textLength: textLength, limit: limit) { base, lineStart, lineEnd, _ in
                var s = lineStart
                var e = lineEnd
                while s < e, (isTrimCharacter(base[s]) || table[Int(base[s])] & Flag.whitespace != 0 || isDecorationUnit(base[s])) {
                    s += 1
                }
                while e > s, (isTrimCharacter(base[e - 1]) || table[Int(base[e - 1])] & Flag.whitespace != 0 || isDecorationUnit(base[e - 1])) {
                    e -= 1
                }
                let trimmedLen = e - s
                guard trimmedLen >= 2, trimmedLen <= 16, base[e - 1] != periodUnit else { return true }
                var i = s
                while i + 1 < e {
                    if base[i] == 0x76EE, (base[i + 1] == 0x5F55 || base[i + 1] == 0x9304) {
                        found = true
                        return false
                    }
                    i += 1
                }
                return true
            }
            return found
        }

        private func makeTitle(_ marker: Marker) -> String {
            switch source {
            case .direct(let units):
                guard let base = units.baseAddress else { return "" }
                return String(decoding: UnsafeBufferPointer(start: base + marker.location, count: marker.length),
                              as: UTF16.self)
            case .chunked:
                return text.substring(with: NSRange(location: marker.location, length: marker.length))
            }
        }

        private mutating func appendChapter(title: String?, location: Int, length: Int) {
            guard length > 0 else { return }

            if length <= ChineseNovelChapterParser.maxChapterLength {
                descriptors.append(ChapterDescriptor(title: title, location: location, length: length))
            } else {
                appendSplitChapters(title: title, location: location, length: length)
            }
        }

        private mutating func appendSplitChapters(title: String?, location: Int, length: Int) {
            let stopThreshold = title != nil
                ? ChineseNovelChapterParser.maxChapterLength
                : (ChineseNovelChapterParser.targetChapterLength + ChineseNovelChapterParser.splitSearchWindow)

            var cursor = location
            let upperBound = location + length
            while cursor < upperBound {
                if upperBound - cursor <= stopThreshold {
                    descriptors.append(ChapterDescriptor(title: title, location: cursor, length: upperBound - cursor))
                    break
                }
                let split = splitLocation(from: cursor, upperBound: upperBound)
                descriptors.append(ChapterDescriptor(title: title, location: cursor, length: split - cursor))
                cursor = split
            }
        }

        private func splitLocation(from start: Int, upperBound: Int) -> Int {
            let desired = min(start + ChineseNovelChapterParser.targetChapterLength, upperBound)
            if desired >= upperBound { return upperBound }

            let window = ChineseNovelChapterParser.splitSearchWindow
            let lowerBound = max(start + 1, desired - window)
            let forwardBound = min(upperBound - 1, desired + window)

            switch source {
            case .direct(let units):
                guard let base = units.baseAddress else {
                    return composedCharacterBoundary(proposed: desired, from: start, upperBound: upperBound)
                }
                if let backward = lineBreakLocation(in: base, baseOffset: 0,
                                                    from: min(desired, upperBound - 1), through: lowerBound,
                                                    upperBound: upperBound, reversed: true),
                   backward > start {
                    return backward
                }
                if let forward = lineBreakLocation(in: base, baseOffset: 0,
                                                   from: desired, through: forwardBound,
                                                   upperBound: upperBound, reversed: false),
                   forward > start {
                    return forward
                }

            case .chunked:
                let sliceStart = lowerBound
                let sliceEnd = min(upperBound, forwardBound + 2)
                let sliceLength = sliceEnd - sliceStart
                if sliceLength > 0 {
                    let scratch = UnsafeMutablePointer<unichar>.allocate(capacity: sliceLength)
                    defer { scratch.deallocate() }
                    text.getCharacters(scratch, range: NSRange(location: sliceStart, length: sliceLength))
                    let ptr = UnsafePointer(scratch)
                    if let backward = lineBreakLocation(in: ptr, baseOffset: sliceStart,
                                                        from: min(desired, upperBound - 1), through: lowerBound,
                                                        upperBound: upperBound, reversed: true),
                       backward > start {
                        return backward
                    }
                    if let forward = lineBreakLocation(in: ptr, baseOffset: sliceStart,
                                                       from: desired, through: forwardBound,
                                                       upperBound: upperBound, reversed: false),
                       forward > start {
                        return forward
                    }
                }
            }

            return composedCharacterBoundary(proposed: desired, from: start, upperBound: upperBound)
        }

        private func lineBreakLocation(
            in base: UnsafePointer<unichar>,
            baseOffset: Int,
            from start: Int,
            through end: Int,
            upperBound: Int,
            reversed: Bool
        ) -> Int? {
            var index = start
            if reversed {
                while index >= end {
                    if let location = locationAfterLineBreak(in: base, baseOffset: baseOffset, at: index, upperBound: upperBound) {
                        return location
                    }
                    index -= 1
                }
            } else {
                while index <= end {
                    if let location = locationAfterLineBreak(in: base, baseOffset: baseOffset, at: index, upperBound: upperBound) {
                        return location
                    }
                    index += 1
                }
            }
            return nil
        }

        @inline(__always)
        private func locationAfterLineBreak(
            in base: UnsafePointer<unichar>,
            baseOffset: Int,
            at index: Int,
            upperBound: Int
        ) -> Int? {
            let character = base[index - baseOffset]
            if character == 0x0A || character == 0x85 || (character & 0xFFFE) == 0x2028 {
                return index + 1
            }
            if character == 0x0D {
                if index + 1 < upperBound {
                    let next = (index + 1 - baseOffset) >= 0 ? base[index + 1 - baseOffset] : text.character(at: index + 1)
                    if next == 0x0A { return index + 2 }
                }
                return index + 1
            }
            return nil
        }

        // Rare path (no line break within the search window); keeps NSString's notion of
        // composed character sequences so surrogate pairs and combining marks are never split.
        private func composedCharacterBoundary(proposed: Int, from start: Int, upperBound: Int) -> Int {
            let location = min(max(proposed, start + 1), upperBound)
            if location >= upperBound { return upperBound }

            let range = text.rangeOfComposedCharacterSequence(at: location)
            if range.location <= start {
                return min(max(range.upperBound, location + 1), upperBound)
            }
            return range.location
        }
    }

    @inline(__always)
    private static func isTrimCharacter(_ character: unichar) -> Bool {
        switch character {
        case 9, 32, 0x3000, 0xFEFF:
            return true
        default:
            return false
        }
    }
}

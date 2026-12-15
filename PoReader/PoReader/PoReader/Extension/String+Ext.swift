import UIKit
import PoText
import CryptoKit

extension NSString {

    struct PageLayout {
        let range: NSRange
        let usedSize: CGSize
    }

    /// Collect UTF-16 chapter offsets without retaining any display layouts.
    func parseToPage(attributes: [NSAttributedString.Key: Any], constraintSize: CGSize) -> [NSRange] {
        var ranges = [NSRange]()
        enumeratePageLayouts(attributes: attributes, constraintSize: constraintSize, computesUsedSize: false) { page in
            ranges.append(page.range)
            return true
        }
        return ranges
    }

    func parseToPageLayouts(attributes: [NSAttributedString.Key: Any], constraintSize: CGSize) -> [PageLayout] {
        var pages = [PageLayout]()
        enumeratePageLayouts(attributes: attributes, constraintSize: constraintSize) { page in
            pages.append(page)
            return true
        }
        return pages
    }

    // MARK: - Streaming core

    /// Lays out one page at a time and hands each finished page to `body` right away.
    ///
    /// - Return `false` from `body` to stop early (e.g. the user changed the font size and this job is stale).
    /// - `body` runs synchronously on the calling thread.
    /// - Pass `computesUsedSize: false` if only ranges are needed; `usedSize` is then `.zero`.
    /// - Returns: `true` if every page was produced, `false` if `body` stopped the enumeration.
    @discardableResult
    func enumeratePageLayouts(attributes: [NSAttributedString.Key: Any],
                              constraintSize: CGSize,
                              engine: PoText.LayoutEngine = Appearance.readerEngine,
                              computesUsedSize: Bool = true,
                              _ body: (PageLayout) -> Bool) -> Bool {
        guard length > 0, constraintSize.width > 0, constraintSize.height > 0 else { return true }
        let text = PoText(NSAttributedString(string: self as String, attributes: attributes))
        return text.enumeratePages(in: constraintSize, engine: engine, environment: PoText.Environment(scale: 1)) { page in
            body(PageLayout(range: NSRange(page.utf16Range), usedSize: computesUsedSize ? page.size : .zero))
        }
    }
}

// MARK: - String - MD5
extension String {
    public var md5: String {
        if let data = self.data(using: .utf8, allowLossyConversion: true) {
            let digest = Insecure.MD5.hash(data: data)
            return digest.map({ String(format: "%02hhx", $0) }).joined()
        } else {
            return self
        }
    }
}

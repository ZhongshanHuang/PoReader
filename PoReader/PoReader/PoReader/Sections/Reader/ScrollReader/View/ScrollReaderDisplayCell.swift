import UIKit
import SnapKit
import PoText

final class ScrollReaderDisplayCell: UICollectionViewCell {
    
    static let identifier = "ScrollReaderDisplayCell"
    
    var pageItem: PageItem? {
        didSet { textLabel.showPage(pageItem?.content ?? "") }
    }

    private let textLabel = PoLabel.readerBody()

    func readingRange(at y: CGFloat) -> Range<Int>? {
        guard let item = pageItem else { return nil }
        guard let layout = textLabel.displayedLayout,
              let line = layout.lines.first(where: { $0.rect.maxY > y + 0.5 }) ?? layout.lines.last else {
            return item.utf16Range
        }
        let start = item.utf16Range.lowerBound
        return (start + line.displayRange.lowerBound)..<(start + line.displayRange.upperBound)
    }

    /// Only needed on a jump into the middle of a page. Use the same layout as the label.
    static func lineOffset(in item: PageItem, at location: Int) -> CGFloat {
        let text = PoText(NSAttributedString(string: item.content, attributes: Appearance.attributes))
        let layout = Appearance.readerEngine.layout(text, in: .init(width: Appearance.displayRect.width))
        let offset = location - item.utf16Range.lowerBound
        return layout.lines.first { $0.displayRange.contains(offset) }?.rect.minY ?? 0
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        
        contentView.addSubview(textLabel)
        textLabel.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(UIEdgeInsets(top: 0, left: Appearance.displayInsets.left, bottom: 0, right: Appearance.displayInsets.right))
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

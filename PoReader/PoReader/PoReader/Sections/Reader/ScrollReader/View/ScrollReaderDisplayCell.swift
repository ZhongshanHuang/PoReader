import UIKit
import SnapKit
import PoText

final class ScrollReaderDisplayCell: UICollectionViewCell {
    
    static let identifier = "ScrollReaderDisplayCell"
    
    var pageItem: PageItem? {
        didSet { textLabel.showPage(pageItem?.content ?? "") }
    }

    private let textLabel = PoLabel.readerBody()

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

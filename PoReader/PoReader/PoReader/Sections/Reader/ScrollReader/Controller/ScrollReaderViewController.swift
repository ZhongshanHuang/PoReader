import UIKit
import SnapKit

extension ScrollReaderViewController {
    enum LoadState {
        case idle
        case loading
        case noMore
    }
}

class ScrollReaderViewController: BaseViewController {
    
    // MARK: - Properties
    var book: (any BookResource)?
    var database = Database.shared
    var onDeinit: (() -> Void)?

    private let dataSource = ReaderDataSource()
    private let bottomBar = ReaderBottomBar()
    private var hideStatusBar = true
    private var dataList: [ChapterModel] = []
    private var nextLoadState: LoadState = .idle
    private var previousLoadState: LoadState = .idle
    private var isDragUp: Bool = true
    private var loadTask: Task<Void, Never>?
    private var restoredOffsetY: CGFloat?
    
    private let flowLayout: UICollectionViewFlowLayout = {
        let flowLayout = UICollectionViewFlowLayout()
        flowLayout.scrollDirection = .vertical
        flowLayout.minimumInteritemSpacing = 0
        flowLayout.minimumLineSpacing = Appearance.lineSpacing
        flowLayout.sectionInset.top = Appearance.displayRect.minY
        return flowLayout
    }()
    
    private lazy var collectionView: UICollectionView = {
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.backgroundColor = Appearance.readerBackgroundColor
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsVerticalScrollIndicator = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.scrollsToTop = false
        collectionView.register(ScrollReaderDisplayCell.self, forCellWithReuseIdentifier: ScrollReaderDisplayCell.identifier)
        return collectionView
    }()
    
    isolated deinit {
        loadTask?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        onDeinit?()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        setupUI()
        setupDataSource()
        registerForNotification()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        savePageLocation()
    }
    
    private func setupUI() {
        title = book?.name.components(separatedBy: ".").first
        poNavigationBarConfig.isHidden = true
        
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        
        bottomBar.isHidden = true
        bottomBar.delegate = self
        view.addSubview(bottomBar)
        bottomBar.snp.makeConstraints { (make) in
            make.left.bottom.right.equalToSuperview()
            let height: CGFloat = (UIApplication.shared.currentKeyWindow?.safeAreaInsets.bottom ?? 0) + 110
            make.height.equalTo(height)
        }
    }
    
    private func setupDataSource() {
        dataSource.name = book?.name
        dataSource.sourcePath = book?.localPath

        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.dataSource.loadChapters()
            guard !Task.isCancelled else { return }
            if let book = self.book {
                let saved = (try? database.pageLocation(forBook: book.name)) ?? PageLocation()
                guard let page = dataSource.restoredPageLocation(saved) else { return }
                self.showPageItem(chapterIndex: page.chapterIndex, subrangeIndex: page.subrangeIndex)
            }
        }
    }

    private func scrollOffset(in chapter: ChapterModel, before page: Int) -> CGFloat {
        chapter.subrangeHeight(before: page) + CGFloat(page) * flowLayout.minimumLineSpacing
    }

    private func showPageItem(chapterIndex: Int, subrangeIndex: Int) {
        guard let location = dataSource.resolvedPageLocation(chapterIndex: chapterIndex, subrangeIndex: subrangeIndex) else { return }
        
        // 为保持章节顺序，必须先清除原来的章节
        dataList.removeAll()
        
        let chapter = dataSource.chapters[location.chapterIndex]
        dataList.append(chapter)
        if location.subrangeIndex >= chapter.subranges.count - 2, chapter.idx + 1 < dataSource.chapters.count {
            dataList.append(dataSource.chapters[chapter.idx + 1])
        }
        nextLoadState = .idle
        previousLoadState = .idle
        collectionView.reloadData()
        view.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        var y = scrollOffset(in: chapter, before: location.subrangeIndex)
        if let offset = dataSource.readingLocation,
           let item = dataSource.pageItem(atChapter: location.chapterIndex, subrangeIndex: location.subrangeIndex),
           item.utf16Range.contains(offset), offset > item.utf16Range.lowerBound {
            y += ScrollReaderDisplayCell.lineOffset(in: item, at: offset)
        }
        let maxY = max(0, collectionView.contentSize.height - collectionView.bounds.height)
        collectionView.setContentOffset(CGPoint(x: 0, y: min(y, maxY)), animated: false)
        // Near the end of the book the last line cannot scroll all the way to the top.
        restoredOffsetY = collectionView.bounds.minY
    }
    
    // 观察应用事件，保存当前阅读位置
    private var observers: [any NSObjectProtocol] = []
    private func registerForNotification() {
        observers = [UIApplication.willResignActiveNotification, UIApplication.willTerminateNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.savePageLocation()
                }
            }
        }
    }
    
    // visibleCells has no guaranteed order. Use the reading area's first visible line.
    private var readingCell: ScrollReaderDisplayCell? {
        let top = collectionView.bounds.minY + flowLayout.sectionInset.top
        return collectionView.visibleCells.compactMap { $0 as? ScrollReaderDisplayCell }
            .filter { $0.frame.maxY > top }
            .min { $0.frame.minY < $1.frame.minY }
    }

    private var readingRange: Range<Int>? {
        if let restoredOffsetY, abs(collectionView.bounds.minY - restoredOffsetY) < 0.5,
           let offset = dataSource.readingLocation {
            return offset..<(offset + 1)
        }
        guard let cell = readingCell else { return nil }
        return cell.readingRange(at: collectionView.bounds.minY + flowLayout.sectionInset.top - cell.frame.minY)
    }

    // MARK: - Selector
    @objc
    private func savePageLocation() {
        guard let range = readingRange, let book else { return }
        do {
            try dataSource.saveReadingPosition(in: range, forBook: book.name, database: database)
        } catch {
            print("保存阅读进度失败", error)
        }
    }
    
    @objc
    private func showOrHideBar() {
        let hidden = poNavigationBarConfig.isHidden ?? false
        let duration = TimeInterval(UINavigationController.hideShowBarDuration)

        if hidden { // 当前隐藏状态
            bottomBar.isHidden = false
            
            if let currentPage = readingCell?.pageItem {
                bottomBar.progress = currentPage.progress
            }

            UIView.animate(withDuration: duration, animations: {
                self.bottomBar.snp.updateConstraints { (make) in
                    make.bottom.equalToSuperview()
                }
                self.bottomBar.superview?.layoutIfNeeded()
            }, completion: nil)

        } else {
            let bottomBarH = bottomBar.frame.height
            UIView.animate(withDuration: duration, animations: {
                self.bottomBar.snp.updateConstraints { (make) in
                    make.bottom.equalToSuperview().offset(bottomBarH)
                }
                self.bottomBar.superview?.layoutIfNeeded()
            }) { (_) in
                self.bottomBar.isHidden = true
            }
        }

        hideStatusBar = !hidden
        setNeedsStatusBarAppearanceUpdate()
        poNavigationBarConfig.isHidden = !hidden
        flushBarConfigure(true)
    }

    // MARK: - Touches

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        showOrHideBar()
    }

    // MARK - States bar
    override var prefersStatusBarHidden: Bool {
        return hideStatusBar
    }
    
}

extension ScrollReaderViewController: UICollectionViewDataSource {

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        return dataList.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let count = dataList[section].subranges.count
        return count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ScrollReaderDisplayCell.identifier, for: indexPath) as! ScrollReaderDisplayCell
        let chapter = dataList[indexPath.section]
        let pageItem = dataSource.pageItem(atChapter: chapter.idx, subrangeIndex: indexPath.item)
        cell.pageItem = pageItem
        return cell
    }

}

extension ScrollReaderViewController: UICollectionViewDelegateFlowLayout {
    
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let height = dataList[indexPath.section].subSize(at: indexPath.item).height
        return CGSize(width: view.bounds.width, height: height)
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        showOrHideBar()
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        restoredOffsetY = nil
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        isDragUp = velocity.y >= 0
    }
    
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset
        if isDragUp { // next
            if nextLoadState != .idle { return }
            
            // 还有1屏内容时预解析下一章节
            if offset.y >= scrollView.contentSize.height - scrollView.bounds.height * 2 {
                print("触发上拉")
                if let currentChapter = dataList.last {
                    if currentChapter.idx + 1 < dataSource.chapters.count {
                        dataList.append(dataSource.chapters[currentChapter.idx + 1])
                        collectionView.reloadData()
                    } else {
                        nextLoadState = .noMore
                    }
                }
            }
        } else { // previous
            if previousLoadState != .idle { return }
            
            // 还有1屏内容时预解析上一章节
            if offset.y <= scrollView.bounds.height {
                print("触发下拉")
                if let currentChapter = dataList.first {
                    if currentChapter.idx - 1 >= 0 {
                        let previousChapter = dataSource.chapters[currentChapter.idx - 1]
                        dataList.insert(previousChapter, at: 0)
                        collectionView.reloadData()
                        let gaps = CGFloat(max(0, previousChapter.subranges.count - 1)) * flowLayout.minimumLineSpacing
                        let height = previousChapter.totalSubrangeHeight() + gaps + flowLayout.sectionInset.top
                        collectionView.contentOffset = CGPoint(x: offset.x, y: offset.y + height)
                    } else {
                        previousLoadState = .noMore
                    }
                }
            }
        }
        
    }
    
}

// MARK: - ReaderBottomBarDelegate

extension ScrollReaderViewController: ReaderBottomBarDelegate {
    
    func readerBottomBar(_ bottomBar: ReaderBottomBar, didClickButton type: ReaderBottomBar.TouchEventType) {
        if (type == .progressForward || type == .progressBackward) {
            var currentProgress = bottomBar.progress
            if (type == .progressForward) {
                if currentProgress < 0.001 { return }
                currentProgress -= 0.001
            } else {
                if currentProgress > 0.999 { return }
                currentProgress += 0.001
            }
            bottomBar.progress = currentProgress

            if let chapter = dataSource.chapters.last {
                let totalLength = chapter.range.upperBound - 1
                let location = currentProgress * Float(totalLength)
                if let (chapterIndex, subrangeIndex) = dataSource.selectPage(at: Int(location)) {
                    showPageItem(chapterIndex: chapterIndex, subrangeIndex: subrangeIndex)
                }
            }
            return;
        }

        if (type == .fontDecrease || type == .fontIncrease) {
            var currentSize = Appearance.fontSize
            if (type == .fontDecrease) {
                if currentSize < 10 { return }
                currentSize -= 1
            } else if (type == .fontIncrease) {
                if currentSize > 28 { return }
                currentSize += 1
            }
            guard let range = readingRange else { return }
            let offset = dataSource.readingPosition(in: range)
            Appearance.fontSize = currentSize
            dataSource.updateChapterSubrange()
            guard let page = dataSource.selectPage(at: offset) else { return }
            showPageItem(chapterIndex: page.chapterIndex, subrangeIndex: page.subrangeIndex)
        }
    }
        
    func readerBottomBar(_ bottomBar: ReaderBottomBar, didChangeProgressTo value: Float) {
        if let chapter = dataSource.chapters.last {
            let totalLength = chapter.range.upperBound - 1
            let location = value * Float(totalLength)
            if let (chapterIndex, subrangeIndex) = dataSource.selectPage(at: Int(location)) {
                showPageItem(chapterIndex: chapterIndex, subrangeIndex: subrangeIndex)
            }
        }
    }
    
}

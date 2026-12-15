import Foundation

struct PageItem: Sendable {
    /// 章节索引
    let chapterIndex: Int
    /// 章节内部分页索引
    let subrangeIndex: Int
    /// 当前页在全文中的 UTF-16 范围
    let utf16Range: Range<Int>
    /// 分页内容
    let content: String
    /// 进度
    let progress: Float
    /// 书名或者章节名
    let header: String?
}

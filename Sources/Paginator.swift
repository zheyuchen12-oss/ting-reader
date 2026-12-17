import UIKit

/// 一章的排版：把整章文字切成一页一页（TextKit）
final class ChapterLayout {
    let chapterIndex: Int
    let style: LayoutStyle
    let storage: NSTextStorage
    let layoutManager: NSLayoutManager
    private(set) var containers: [NSTextContainer] = []
    /// 每页在 storage 里的字符范围
    private(set) var pages: [NSRange] = []
    /// 标题占了 storage 开头多少个字符（正文下标 + prefix = storage 下标）
    let prefix: Int
    let bodyLength: Int

    init(chapterIndex: Int, title: String, text: String, style: LayoutStyle, theme: Theme) {
        self.chapterIndex = chapterIndex
        self.style = style
        let attr = ChapterLayout.attributed(title: title, text: text, style: style, theme: theme)
        prefix = (title + "\n").utf16.count
        bodyLength = (text as NSString).length
        storage = NSTextStorage(attributedString: attr)
        layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = false
        storage.addLayoutManager(layoutManager)
        paginate()
    }

    static func attributed(title: String, text: String, style: LayoutStyle, theme: Theme) -> NSAttributedString {
        let fs = style.fontSize
        let font = UIFont(name: "PingFangSC-Regular", size: fs) ?? UIFont.systemFont(ofSize: fs)
        let tfont = UIFont(name: "PingFangSC-Semibold", size: fs * 1.32) ?? UIFont.boldSystemFont(ofSize: fs * 1.32)

        let tp = NSMutableParagraphStyle()
        tp.lineSpacing = fs * 0.4
        tp.paragraphSpacing = fs * 1.6
        tp.paragraphSpacingBefore = fs * 0.6
        tp.lineBreakMode = .byWordWrapping

        let bp = NSMutableParagraphStyle()
        bp.firstLineHeadIndent = fs * 2
        bp.lineSpacing = fs * (style.lineMul - 1)
        bp.paragraphSpacing = style.paraSpacing
        bp.alignment = .justified
        bp.lineBreakMode = .byWordWrapping

        let s = NSMutableAttributedString(string: title + "\n",
                                          attributes: [.font: tfont, .paragraphStyle: tp, .foregroundColor: theme.text])
        s.append(NSAttributedString(string: text,
                                    attributes: [.font: font, .paragraphStyle: bp, .foregroundColor: theme.text,
                                                 .kern: fs * 0.04]))
        return s
    }

    private func paginate() {
        let size = style.pageSize
        let total = layoutManager.numberOfGlyphs
        var guardCount = 0
        while guardCount < 2000 {
            guardCount += 1
            let c = NSTextContainer(size: size)
            c.lineFragmentPadding = 0
            layoutManager.addTextContainer(c)
            let gr = layoutManager.glyphRange(for: c)
            if gr.length == 0 {
                if containers.isEmpty {
                    containers.append(c)
                    pages.append(NSRange(location: 0, length: 0))
                } else {
                    layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
                }
                break
            }
            containers.append(c)
            pages.append(layoutManager.characterRange(forGlyphRange: gr, actualGlyphRange: nil))
            if NSMaxRange(gr) >= total { break }
        }
    }

    static func countPages(title: String, text: String, style: LayoutStyle) -> Int {
        let attr = attributed(title: title, text: text, style: style, theme: Theme.all[0])
        let storage = NSTextStorage(attributedString: attr)
        let lm = NSLayoutManager()
        lm.allowsNonContiguousLayout = false
        storage.addLayoutManager(lm)
        let total = lm.numberOfGlyphs
        var n = 0
        while n < 2000 {
            let c = NSTextContainer(size: style.pageSize)
            c.lineFragmentPadding = 0
            lm.addTextContainer(c)
            let gr = lm.glyphRange(for: c)
            if gr.length == 0 { break }
            n += 1
            if NSMaxRange(gr) >= total { break }
        }
        return max(n, 1)
    }

    func recolor(_ theme: Theme) {
        storage.addAttribute(.foregroundColor, value: theme.text, range: NSRange(location: 0, length: storage.length))
    }

    var pageCount: Int { pages.count }

    /// 正文下标 → 第几页
    func pageIndex(forBodyOffset o: Int) -> Int {
        let s = o + prefix
        var lo = 0, hi = pages.count - 1, ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if pages[mid].location <= s { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }

    /// 第几页开头对应的正文下标
    func bodyOffset(ofPage p: Int) -> Int {
        guard p >= 0, p < pages.count else { return 0 }
        return max(0, pages[p].location - prefix)
    }

    func storageRange(body r: NSRange) -> NSRange {
        NSRange(location: r.location + prefix, length: r.length)
    }

    /// 页面上某个点是哪个字（返回正文下标）
    func bodyOffset(at point: CGPoint, page: Int) -> Int? {
        guard page >= 0, page < containers.count else { return nil }
        let c = containers[page]
        var frac: CGFloat = 0
        let gi = layoutManager.glyphIndex(for: point, in: c, fractionOfDistanceThroughGlyph: &frac)
        let ci = layoutManager.characterIndexForGlyph(at: gi)
        let b = ci - prefix
        return b < 0 ? 0 : min(b, bodyLength)
    }
}

/// 一页的样子：顶上小字章节名、正文、底下页码时间电量
final class PageView: UIView {
    let layout: ChapterLayout
    let page: Int
    var theme: Theme { didSet { setNeedsDisplay() } }
    var header: String
    var pageLabel: String { didSet { setNeedsDisplay() } }
    var highlight: NSRange? { didSet { if oldValue != highlight { setNeedsDisplay() } } }   // 正文下标
    var flash: NSRange? { didSet { setNeedsDisplay() } }
    var textOrigin: CGPoint = .zero

    static let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()

    init(layout: ChapterLayout, page: Int, theme: Theme, header: String, pageLabel: String, origin: CGPoint) {
        self.layout = layout
        self.page = page
        self.theme = theme
        self.header = header
        self.pageLabel = pageLabel
        self.textOrigin = origin
        super.init(frame: .zero)
        isOpaque = true
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        theme.bg.setFill()
        ctx.fill(bounds)
        let small = UIFont.systemFont(ofSize: 12.5)
        let subAttrs: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: theme.sub]
        let m = layout.style.margin

        // 顶部章节名
        let headerY = textOrigin.y - 30
        (header as NSString).draw(with: CGRect(x: m, y: headerY, width: bounds.width - 2 * m, height: 18),
                                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: subAttrs, context: nil)

        guard page < layout.containers.count else { return }
        let c = layout.containers[page]
        let lm = layout.layoutManager
        let gr = lm.glyphRange(for: c)
        let pageChars = layout.pages[page]

        func fill(_ body: NSRange?, _ color: UIColor) {
            guard let body = body else { return }
            let sr = NSIntersectionRange(layout.storageRange(body: body), pageChars)
            guard sr.length > 0 else { return }
            let hg = lm.glyphRange(forCharacterRange: sr, actualCharacterRange: nil)
            color.setFill()
            let lineH = layout.style.fontSize * 1.42
            lm.enumerateEnclosingRects(forGlyphRange: hg, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: c) { r, _ in
                var rr = r.offsetBy(dx: self.textOrigin.x, dy: self.textOrigin.y)
                rr.size.height = min(rr.height, lineH)
                rr = rr.insetBy(dx: -3, dy: -2)
                UIBezierPath(roundedRect: rr, cornerRadius: 5).fill()
            }
        }
        fill(highlight, theme.highlight)
        fill(flash, theme.flash)
        lm.drawGlyphs(forGlyphRange: gr, at: textOrigin)

        // 底部：左页码，右时间和电量
        let footerY = bounds.height - safeBottom - 24
        (pageLabel as NSString).draw(at: CGPoint(x: m, y: footerY), withAttributes: subAttrs)
        let time = PageView.timeFmt.string(from: Date())
        let tsize = (time as NSString).size(withAttributes: subAttrs)
        let bw: CGFloat = 22, bh: CGFloat = 11
        let bx = bounds.width - m - bw - 2
        let tx = bx - 8 - tsize.width
        (time as NSString).draw(at: CGPoint(x: tx, y: footerY), withAttributes: subAttrs)
        let by = footerY + (tsize.height - bh) / 2
        let body = UIBezierPath(roundedRect: CGRect(x: bx, y: by, width: bw, height: bh), cornerRadius: 2.5)
        theme.sub.setStroke(); body.lineWidth = 1; body.stroke()
        theme.sub.setFill()
        UIBezierPath(roundedRect: CGRect(x: bx + bw + 0.5, y: by + 3.5, width: 1.8, height: bh - 7), cornerRadius: 0.8).fill()
        var level = UIDevice.current.batteryLevel
        if level < 0 { level = 0.8 }
        UIBezierPath(roundedRect: CGRect(x: bx + 2, y: by + 2, width: (bw - 4) * CGFloat(level), height: bh - 4), cornerRadius: 1.5).fill()
    }

    var safeBottom: CGFloat = 0
}

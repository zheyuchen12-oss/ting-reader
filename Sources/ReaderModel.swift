import UIKit
import Combine

/// 阅读页的大脑：管排版、翻页、和听书同步
final class ReaderModel: ObservableObject, PagerDataSource {
    let book: Book
    let library: Library
    let settings: ReaderSettings
    let audio: AudioController

    weak var pager: PagerView?

    @Published private(set) var chapter = 0
    @Published private(set) var page = 0
    @Published var menuShown = false
    @Published var following = true          // 听书时页面跟着声音走
    @Published private(set) var totalPages: Int?
    @Published var toast: String?
    @Published var longPress: (offset: Int, point: CGPoint)?

    private var chapterStarts: [Int] = []     // 每章在全书的第几页开始
    private var layouts: [Int: ChapterLayout] = [:]
    private var pageSize: CGSize = .zero
    private var safe: UIEdgeInsets = .zero
    private var style: LayoutStyle?
    private var bag = Set<AnyCancellable>()
    private var countToken = 0
    private var pendingOffset: Int?
    private var flashRange: (chapter: Int, range: NSRange)?
    private var toastWork: DispatchWorkItem?

    init(book: Book, library: Library, settings: ReaderSettings, audio: AudioController) {
        self.book = book
        self.library = library
        self.settings = settings
        self.audio = audio
        let pos = library.position(book)
        chapter = min(max(pos?.chapter ?? 0, 0), max(book.chapters.count - 1, 0))
        pendingOffset = pos?.offset ?? 0
        if audio.book?.id == book.id, audio.active, let seg = audio.currentSeg {
            chapter = audio.chapter
            pendingOffset = seg.start
        }
        UIDevice.current.isBatteryMonitoringEnabled = true

        settings.$styleVersion.dropFirst().debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.relayout() }.store(in: &bag)
        settings.$themeIndex.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.retheme() }.store(in: &bag)
        audio.$segIndex.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.audioMoved() }.store(in: &bag)
        audio.$chapter.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.audioMoved() }.store(in: &bag)
        audio.$time.receive(on: RunLoop.main)
            .sink { [weak self] t in self?.checkSpill(t) }.store(in: &bag)
        Timer.publish(every: 30, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.pager?.current?.setNeedsDisplay() }.store(in: &bag)
    }

    var chapterTitle: String { book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : "" }
    var theme: Theme { settings.theme }

    var isListeningHere: Bool { audio.book?.id == book.id && audio.active }

    // MARK: 排版

    var textOrigin: CGPoint {
        CGPoint(x: CGFloat(settings.margin), y: max(safe.top, 20) + 40)
    }

    private func computeStyle() -> LayoutStyle? {
        guard pageSize.width > 0 else { return nil }
        let m = CGFloat(settings.margin)
        let top = max(safe.top, 20) + 40
        let bottom = max(safe.bottom, 12) + 40
        let size = CGSize(width: pageSize.width - 2 * m, height: pageSize.height - top - bottom)
        return settings.style(pageSize: size)
    }

    func layout(_ ch: Int) -> ChapterLayout? {
        guard let st = style, ch >= 0, ch < book.chapters.count else { return nil }
        if let l = layouts[ch], l.style == st { return l }
        guard let d = book.chapter(ch) else { return nil }
        let l = ChapterLayout(chapterIndex: ch, title: d.title, text: d.text, style: st, theme: theme)
        layouts[ch] = l
        if layouts.count > 6 {
            for k in layouts.keys where abs(k - chapter) > 2 { layouts[k] = nil }
        }
        return l
    }

    func pagerSizeChanged(_ size: CGSize, safe: UIEdgeInsets) {
        let changed = size != pageSize || safe != self.safe
        pageSize = size
        self.safe = safe
        if changed { relayout() }
    }

    private func relayout() {
        let keep = currentBodyOffset() ?? pendingOffset ?? 0
        style = computeStyle()
        layouts.removeAll()
        guard style != nil else { return }
        pendingOffset = nil
        go(chapter: chapter, offset: keep, save: false)
        countAllPages()
    }

    private func retheme() {
        for l in layouts.values { l.recolor(theme) }
        if let r = pager?.currentRef { pager?.show(r) }
        objectWillChange.send()
    }

    /// 后台把整本书排一遍，算出总页数
    private func countAllPages() {
        guard let st = style else { return }
        countToken += 1
        let token = countToken
        let b = book
        totalPages = nil
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var starts: [Int] = []
            var total = 0
            for i in 0..<b.chapters.count {
                if self?.countToken != token { return }
                starts.append(total)
                if let d = b.chapter(i) {
                    total += ChapterLayout.countPages(title: d.title, text: d.text, style: st)
                } else {
                    total += 1
                }
            }
            DispatchQueue.main.async {
                guard let self = self, self.countToken == token else { return }
                self.chapterStarts = starts
                self.totalPages = total
                self.pager?.current?.pageLabel = self.pageLabel(chapter: self.chapter, page: self.page)
            }
        }
    }

    func pageLabel(chapter ch: Int, page p: Int) -> String {
        if let t = totalPages, ch < chapterStarts.count {
            return "\(chapterStarts[ch] + p + 1)/\(t)"
        }
        let n = layouts[ch]?.pageCount ?? 1
        return "\(p + 1)/\(n)"
    }

    // MARK: PagerDataSource

    func makePage(_ ref: PageRef) -> PageView? {
        guard let l = layout(ref.chapter), ref.page >= 0, ref.page < l.pageCount else { return nil }
        let v = PageView(layout: l, page: ref.page, theme: theme, header: book.chapters[ref.chapter].title,
                         pageLabel: pageLabel(chapter: ref.chapter, page: ref.page), origin: textOrigin)
        v.safeBottom = max(safe.bottom, 12)
        v.highlight = highlightRange(for: ref.chapter)
        if let f = flashRange, f.chapter == ref.chapter { v.flash = f.range }
        return v
    }

    func neighbor(of ref: PageRef, dir: Int) -> PageRef? {
        guard let l = layout(ref.chapter) else { return nil }
        if dir > 0 {
            if ref.page + 1 < l.pageCount { return PageRef(chapter: ref.chapter, page: ref.page + 1) }
            if ref.chapter + 1 < book.chapters.count, layout(ref.chapter + 1) != nil { return PageRef(chapter: ref.chapter + 1, page: 0) }
            return nil
        } else {
            if ref.page > 0 { return PageRef(chapter: ref.chapter, page: ref.page - 1) }
            if ref.chapter > 0, let pl = layout(ref.chapter - 1) { return PageRef(chapter: ref.chapter - 1, page: pl.pageCount - 1) }
            return nil
        }
    }

    func pagerDidTurn(to ref: PageRef, byUser: Bool) {
        chapter = ref.chapter
        page = ref.page
        if byUser {
            menuShown = false
            if isListeningHere && audio.isPlaying { following = false }
        }
        if !(isListeningHere && audio.isPlaying && following) {
            saveHere()
        }
    }

    func pagerTapMiddle() {
        longPress = nil
        menuShown.toggle()
    }

    func pagerLongPress(ref: PageRef, bodyOffset: Int, point: CGPoint) {
        menuShown = false
        longPress = (bodyOffset, point)
    }

    func pagerEdgeReached(dir: Int) {
        showToast(dir > 0 ? "已经是最后一页了" : "已经是第一页了")
    }

    // MARK: 跳转

    func currentBodyOffset() -> Int? {
        guard let r = pager?.currentRef, let l = layouts[r.chapter] else { return nil }
        return l.bodyOffset(ofPage: r.page)
    }

    func go(chapter ch: Int, offset: Int, save: Bool = true, flash: NSRange? = nil) {
        guard let l = layout(ch) else {
            chapter = min(max(ch, 0), max(book.chapters.count - 1, 0))
            pendingOffset = offset
            return
        }
        if let f = flash {
            flashRange = (ch, f)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self = self else { return }
                self.flashRange = nil
                self.pager?.current?.flash = nil
            }
        }
        let p = l.pageIndex(forBodyOffset: offset)
        chapter = ch
        page = p
        pager?.show(PageRef(chapter: ch, page: p))
        if save { saveHere() }
    }

    func goChapter(_ ch: Int) {
        go(chapter: ch, offset: 0)
        if isListeningHere && audio.isPlaying { following = false }
    }

    private func saveHere() {
        library.save(book, chapter: chapter, offset: layouts[chapter]?.bodyOffset(ofPage: page) ?? 0)
    }

    // MARK: 听书

    private func highlightRange(for ch: Int) -> NSRange? {
        guard isListeningHere, audio.chapter == ch, let s = audio.currentSeg else { return nil }
        return NSRange(location: s.start, length: s.end - s.start)
    }

    /// 从当前这页开始听
    func listenFromHere() {
        let off = currentBodyOffset() ?? 0
        startListening(chapter: chapter, offset: off)
    }

    func startListening(chapter ch: Int, offset: Int) {
        following = true
        if audio.play(book: book, chapter: ch, fromOffset: offset) {
            audioMoved()
        } else {
            showToast("这一章还没配音")
        }
    }

    /// 声音走到哪，页面就翻到哪（跟随模式）
    private func audioMoved() {
        guard let pager = pager else { return }
        let hl = highlightRange(for: pager.currentRef?.chapter ?? -1)
        pager.current?.highlight = hl
        guard isListeningHere, following, let seg = audio.currentSeg, let cur = pager.currentRef else { return }
        guard let l = layout(audio.chapter) else { return }
        // 一句话跨页时，念到下一页的部分再翻
        let target = PageRef(chapter: audio.chapter, page: l.pageIndex(forBodyOffset: seg.start))
        if target == cur { return }
        if cur.chapter == target.chapter, cur.page == target.page + 1,
           l.pageIndex(forBodyOffset: max(seg.end - 1, seg.start)) == cur.page { return }
        if let nx = neighbor(of: cur, dir: 1), nx == target, audio.isPlaying {
            pager.turn(dir: 1, byUser: false)
        } else {
            chapter = target.chapter
            page = target.page
            pager.show(target)
        }
        if let v = pager.current { v.highlight = highlightRange(for: target.chapter) }
    }

    /// 当前这句跨到下一页时，按时间估算念到下一页的位置就翻页
    private func checkSpill(_ t: Double) {
        guard isListeningHere, following, audio.isPlaying, let seg = audio.currentSeg,
              let pager = pager, let cur = pager.currentRef, cur.chapter == audio.chapter,
              let l = layouts[cur.chapter] else { return }
        let pageEnd = NSMaxRange(l.pages[cur.page]) - l.prefix
        guard seg.start < pageEnd, seg.end > pageEnd, seg.end > seg.start else { return }
        let frac = Double(pageEnd - seg.start) / Double(seg.end - seg.start)
        if t >= seg.t0 + (seg.t1 - seg.t0) * frac, let nx = neighbor(of: cur, dir: 1), nx.chapter == cur.chapter {
            pager.turn(dir: 1, byUser: false)
        }
    }

    func backToReading() {
        guard isListeningHere, let seg = audio.currentSeg else { return }
        following = true
        go(chapter: audio.chapter, offset: seg.start, save: false)
        audioMoved()
    }

    func showToast(_ s: String) {
        toast = s
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: w)
    }

    func attach(_ p: PagerView) {
        pager = p
        p.dataSource = self
    }
}

import UIKit

struct PageRef: Equatable {
    var chapter: Int
    var page: Int
}

protocol PagerDataSource: AnyObject {
    func makePage(_ ref: PageRef) -> PageView?
    func neighbor(of ref: PageRef, dir: Int) -> PageRef?
    func pagerDidTurn(to ref: PageRef, byUser: Bool)
    func pagerTapMiddle()
    func pagerLongPress(ref: PageRef, bodyOffset: Int, point: CGPoint)
    func pagerSizeChanged(_ size: CGSize, safe: UIEdgeInsets)
    func pagerEdgeReached(dir: Int)
}

/// 覆盖式翻页：往后翻时当前页带着阴影滑走，露出下面的下一页；往前翻时上一页从左边盖回来
final class PagerView: UIView, UIGestureRecognizerDelegate {
    weak var dataSource: PagerDataSource?
    private(set) var current: PageView?
    private(set) var currentRef: PageRef?
    private var animating = false

    // 拖动中的状态
    private var dragDir = 0
    private var moving: PageView?
    private var under: PageView?
    private var targetRef: PageRef?
    private var lastSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(onLong(_:)))
        lp.minimumPressDuration = 0.45
        pan.delegate = self
        tap.require(toFail: lp)
        addGestureRecognizer(tap)
        addGestureRecognizer(pan)
        addGestureRecognizer(lp)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize && bounds.width > 0 {
            lastSize = bounds.size
            dataSource?.pagerSizeChanged(bounds.size, safe: safeAreaInsets)
        }
        if !animating, moving == nil { current?.frame = bounds }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        if bounds.width > 0 { dataSource?.pagerSizeChanged(bounds.size, safe: safeAreaInsets) }
    }

    func show(_ ref: PageRef) {
        guard let v = dataSource?.makePage(ref) else { return }
        cancelDrag()
        current?.removeFromSuperview()
        v.frame = bounds
        addSubview(v)
        current = v
        currentRef = ref
    }

    private func styleMoving(_ v: PageView) {
        v.layer.shadowColor = UIColor.black.cgColor
        v.layer.shadowOpacity = 0.35
        v.layer.shadowRadius = 10
        v.layer.shadowOffset = CGSize(width: 4, height: 0)
        v.layer.shadowPath = UIBezierPath(rect: CGRect(origin: .zero, size: bounds.size)).cgPath
    }

    private func clearShadow(_ v: PageView?) {
        v?.layer.shadowOpacity = 0
    }

    /// 程序翻页（点击、自动翻页）
    func turn(dir: Int, byUser: Bool) {
        guard !animating, moving == nil, let cur = current, let ref = currentRef else { return }
        guard let nref = dataSource?.neighbor(of: ref, dir: dir), let nv = dataSource?.makePage(nref) else {
            dataSource?.pagerEdgeReached(dir: dir)
            return
        }
        animating = true
        let w = bounds.width
        nv.frame = bounds
        if dir > 0 {
            insertSubview(nv, belowSubview: cur)
            styleMoving(cur)
            UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseOut], animations: {
                cur.frame.origin.x = -w - 20
            }, completion: { _ in
                cur.removeFromSuperview()
                self.clearShadow(cur)
                self.finish(nv, nref, byUser)
            })
        } else {
            nv.frame.origin.x = -w - 20
            addSubview(nv)
            styleMoving(nv)
            UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseOut], animations: {
                nv.frame.origin.x = 0
            }, completion: { _ in
                cur.removeFromSuperview()
                self.clearShadow(nv)
                self.finish(nv, nref, byUser)
            })
        }
    }

    private func finish(_ v: PageView, _ ref: PageRef, _ byUser: Bool) {
        current = v
        currentRef = ref
        animating = false
        dataSource?.pagerDidTurn(to: ref, byUser: byUser)
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let x = g.location(in: self).x
        let w = bounds.width
        if x < w / 3 { turn(dir: -1, byUser: true) }
        else if x > w * 2 / 3 { turn(dir: 1, byUser: true) }
        else { dataSource?.pagerTapMiddle() }
    }

    @objc private func onLong(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let cur = current, let ref = currentRef else { return }
        let p = g.location(in: self)
        let tp = CGPoint(x: p.x - cur.textOrigin.x, y: p.y - cur.textOrigin.y)
        if let off = cur.layout.bodyOffset(at: tp, page: ref.page) {
            dataSource?.pagerLongPress(ref: ref, bodyOffset: off, point: p)
        }
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if let pan = g as? UIPanGestureRecognizer {
            let v = pan.velocity(in: self)
            return abs(v.x) > abs(v.y) && !animating
        }
        return true
    }

    private func cancelDrag() {
        if let m = moving, m !== current { m.removeFromSuperview() }
        if let u = under, u !== current { u.removeFromSuperview() }
        clearShadow(current)
        current?.frame = bounds
        moving = nil; under = nil; dragDir = 0; targetRef = nil
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let w = bounds.width
        let tx = g.translation(in: self).x
        switch g.state {
        case .began:
            guard let cur = current, let ref = currentRef else { return }
            let dir = g.velocity(in: self).x < 0 ? 1 : -1
            guard let nref = dataSource?.neighbor(of: ref, dir: dir), let nv = dataSource?.makePage(nref) else {
                dataSource?.pagerEdgeReached(dir: dir)
                return
            }
            dragDir = dir
            targetRef = nref
            nv.frame = bounds
            if dir > 0 {
                insertSubview(nv, belowSubview: cur)
                under = nv
                moving = cur
                styleMoving(cur)
            } else {
                nv.frame.origin.x = -w
                addSubview(nv)
                moving = nv
                under = cur
                styleMoving(nv)
            }
        case .changed:
            guard let m = moving else { return }
            if dragDir > 0 { m.frame.origin.x = min(0, tx) }
            else { m.frame.origin.x = -w + max(0, tx) }
        case .ended, .cancelled, .failed:
            guard let m = moving, let nref = targetRef else { return }
            let v = g.velocity(in: self).x
            let progress = dragDir > 0 ? -m.frame.origin.x / w : (m.frame.origin.x + w) / w
            var complete = progress > 0.25
            if dragDir > 0 && v < -350 { complete = true }
            if dragDir < 0 && v > 350 { complete = true }
            if dragDir > 0 && v > 300 { complete = false }
            if dragDir < 0 && v < -300 { complete = false }
            if g.state != .ended { complete = false }
            animating = true
            let dir = dragDir
            let underV = under
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut], animations: {
                if dir > 0 { m.frame.origin.x = complete ? -w - 20 : 0 }
                else { m.frame.origin.x = complete ? 0 : -w - 20 }
            }, completion: { _ in
                self.clearShadow(m)
                self.moving = nil; self.under = nil; self.dragDir = 0; self.targetRef = nil
                if complete {
                    if dir > 0 {
                        m.removeFromSuperview()
                        if let u = underV { self.finish(u, nref, true) }
                    } else {
                        underV?.removeFromSuperview()
                        self.finish(m, nref, true)
                    }
                } else {
                    if dir > 0 { underV?.removeFromSuperview() } else { m.removeFromSuperview() }
                    self.animating = false
                }
            })
        default:
            break
        }
    }
}

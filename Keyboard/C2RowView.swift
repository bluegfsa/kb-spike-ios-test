import UIKit

/// C2 键行：外壳（真实按钮）满格相接、底色＝透明（键间缝露出系统背景）；内部圆角白卡＝键面。
/// 【边缘键修复】最左/最右键的可点外壳扩到整行边缘（外圈留白也归该键）→ 按到就灰+出字，杜绝"外半边不灰"。
/// 【高亮修复】按下直接改"按钮自身底色=整格变灰"（点得到的范围必然全灰），白卡按下转透明露出按钮灰底。
final class C2RowView: UIView {
    struct Entry { let button: UIButton; let weight: CGFloat }
    private(set) var entries: [Entry] = []
    var spacing: CGFloat = 6
    var sideInset: CGFloat = 0
    var matchFirstRowKeyWidth = false
    private let firstRowSpacing: CGFloat = 6
    private let firstRowSideInset: CGFloat = 3
    private let firstRowKeyCount = 10
    var visualTop: CGFloat = 6.5
    var visualBottom: CGFloat = 6.5
    var expandsTop = true
    var expandsBottom = true
    private let cardTag = 9_001

    static let separator = UIColor(dynamicProvider: { t in
        t.userInterfaceStyle == .dark ? UIColor(hex: 0x48484A) : UIColor(hex: 0x8A8A90)
    })

    func addKey(_ button: UIButton, weight: CGFloat = 1) {
        entries.append(Entry(button: button, weight: weight))
        addSubview(button) // 高亮完全由按钮自身 isHighlighted 驱动（见各 Button 子类），不再挂 touchDown 目标
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let n = entries.count
        guard n > 0 else { return }
        let W = bounds.width, H = bounds.height
        let totalW = entries.reduce(CGFloat(0)) { $0 + $1.weight }
        let avail = W - 2 * sideInset - CGFloat(n - 1) * spacing
        let visH = max(0, H - visualTop - visualBottom)
        let widths: [CGFloat]
        if matchFirstRowKeyWidth && n >= 3 {
            let w1 = max(0, (W - 2 * firstRowSideInset - CGFloat(firstRowKeyCount - 1) * firstRowSpacing) / CGFloat(firstRowKeyCount))
            let edge = max(0, (W - 2 * sideInset - CGFloat(n - 1) * spacing - CGFloat(n - 2) * w1) / 2)
            widths = [edge] + Array(repeating: w1, count: n - 2) + [edge]
        } else {
            widths = entries.map { max(0, avail * $0.weight / totalW) }
        }
        var vis: [CGRect] = []
        var x = sideInset
        for w in widths {
            vis.append(CGRect(x: x, y: visualTop, width: w, height: visH))
            x += w + spacing
        }
        let dH = max(0, (spacing - 1.5) / 2)
        let halfGap: CGFloat = 0.75
        let dVsym = max(0, ((visualTop + visualBottom) - 1.5) / 2)
        let dVUp: CGFloat
        let dVDown: CGFloat
        if expandsTop && expandsBottom {
            dVUp = dVsym; dVDown = dVsym
        } else {
            dVUp = expandsTop ? max(0, visualTop - halfGap) : 0
            dVDown = expandsBottom ? max(0, visualBottom - halfGap) : 0
        }
        for i in 0..<n {
            let v = vis[i]
            // 【边缘键修复】最左/最右键可点外壳顶到整行边缘（含外圈留白）：白卡向外多伸的 dH 与留白都落在按钮内，
            // 按到就 grey＋出字；白卡外边界仍不越过键沿（见下方 cardMinX/cardMaxX 的 i==0/n-1 分支）。
            let cellL = i == 0 ? 0 : (vis[i - 1].maxX + v.minX) / 2
            let cellR = i == n - 1 ? W : (v.maxX + vis[i + 1].minX) / 2
            let btn = entries[i].button
            btn.frame = CGRect(x: cellL, y: 0, width: max(0, cellR - cellL), height: H)
            // 按钮自身始终透明（不做整格方块，避免灰块撑满键缝）；高亮只体现在圆角白卡上。
            btn.backgroundColor = .clear
            btn.layer.cornerRadius = 0
            btn.clipsToBounds = true
            btn.isUserInteractionEnabled = true
            let card: UIView
            if let ex = btn.viewWithTag(cardTag) {
                card = ex
            } else {
                card = UIView()
                card.tag = cardTag
                card.isUserInteractionEnabled = false
                card.layer.cornerRadius = 7
                card.clipsToBounds = true
                btn.insertSubview(card, at: 0)
            }
            // 白卡＝可见圆角键面：按下变灰（圆角、与静止键面同形，不超键、不填缝），松开回白。
            card.backgroundColor = btn.isHighlighted ? KBColor.pressedKey : KBColor.letterKey
            let cardMinX = i == 0 ? v.minX : v.minX - dH
            let cardMaxX = i == n - 1 ? v.maxX : v.maxX + dH
            let cardRect = CGRect(x: cardMinX, y: v.minY - dVUp,
                                  width: max(0, cardMaxX - cardMinX), height: visH + dVUp + dVDown)
            card.frame = CGRect(x: cardRect.minX - cellL, y: cardRect.minY,
                                width: cardRect.width, height: cardRect.height)
            // 内容中心显式钉到「可见白卡」中心。
            let cellCenterX = (cellL + cellR) / 2
            let dx = cardRect.midX - cellCenterX
            let dy = cardRect.midY - H / 2
            let insets = UIEdgeInsets(top: max(0, dy * 2), left: max(0, dx * 2),
                                      bottom: max(0, -dy * 2), right: max(0, -dx * 2))
            if let sb = btn as? ShiftKeyButton {
                sb.setContentOffset(dx: dx, dy: dy)
            } else if let cb = btn as? ClosureButton {
                if cb.imageView?.image != nil { cb.imageEdgeInsets = insets } else { cb.titleEdgeInsets = insets }
            } else if btn is ModeToggleButton {
                btn.titleEdgeInsets = insets
            }
        }
    }
}

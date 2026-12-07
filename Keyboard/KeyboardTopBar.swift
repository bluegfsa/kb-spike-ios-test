import UIKit

/// 键盘顶部 44pt 功能条（UI v1.5，照微信输入法两态）：
/// · 空态：左 ⚙ 圆钮32 ＋ 右 ↓ 圆钮32；
/// · 输入态：候选占满，右侧裸向下箭头＋竖直分隔线，⚙ 隐藏。
/// 候选栏改用 UICollectionView（横向、cell 复用、只渲染可见 cell）——行业标准做法，解决 UIScrollView+UIStackView 全量布局导致的滑动卡顿。
final class KeyboardTopBar: UIView {
    static let height: CGFloat = 52

    var onSettings: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onCandidate: ((Int) -> Void)?

    private let settingsButton = UIButton(type: .system)
    private let dismissCircleButton = UIButton(type: .system)
    private let dismissArrowButton = UIButton(type: .system)
    private let separatorView = UIView()
    private let pinyinLabel = UILabel()
    private var candidateCollection: UICollectionView!
    private var pinyinTrailing: NSLayoutConstraint!
    private var candidateTrailing: NSLayoutConstraint!

    private var candidatesSelectable = false
    private var candidatesData: [String] = []
    private var translationsData: [String?] = []
    static let cellID = "CandidateCell"

    /// 输入态右侧整块宽：候选↔线10 + 线0.5 + 线↔箭头6 + 箭头热区44 + 右边距8 ≈ 68.5。
    private let inputRightBlock: CGFloat = 68.5

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        setupMiddle()
        setupControls()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func styleCircle(_ btn: UIButton, symbol: String, pointSize: CGFloat, label: String) {
        btn.backgroundColor = KBColor.letterKey
        btn.addTarget(self, action: #selector(circlePressed(_:)), for: .touchDown)
        btn.addTarget(self, action: #selector(circleReleased(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        btn.layer.cornerRadius = 16
        btn.clipsToBounds = true
        btn.isUserInteractionEnabled = true
        btn.accessibilityLabel = label
        btn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(btn)
        addCenteredImage(to: btn, symbol: symbol, pointSize: pointSize, weight: .regular, opticalY: 0)
    }

    private func addCenteredImage(to button: UIButton, symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight, opticalY: CGFloat) {
        button.setImage(nil, for: .normal)
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let iv = UIImageView(image: UIImage(systemName: symbol, withConfiguration: cfg))
        iv.tintColor = KBColor.pinyin
        iv.contentMode = .center
        iv.isUserInteractionEnabled = false
        iv.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(iv)
        NSLayoutConstraint.activate([
            iv.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: opticalY),
        ])
    }

    private func setupControls() {
        styleCircle(settingsButton, symbol: "gearshape", pointSize: 15, label: "设置")
        styleCircle(dismissCircleButton, symbol: "chevron.down", pointSize: 13, label: "收起键盘")
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        dismissCircleButton.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        dismissArrowButton.backgroundColor = .clear
        dismissArrowButton.layer.cornerRadius = 6
        dismissArrowButton.isUserInteractionEnabled = true
        dismissArrowButton.accessibilityLabel = "收起键盘"
        dismissArrowButton.translatesAutoresizingMaskIntoConstraints = false
        dismissArrowButton.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        dismissArrowButton.addTarget(self, action: #selector(arrowPressed(_:)), for: .touchDown)
        dismissArrowButton.addTarget(self, action: #selector(arrowReleased(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(dismissArrowButton)
        addCenteredImage(to: dismissArrowButton, symbol: "chevron.down", pointSize: 13, weight: .medium, opticalY: 0)
        separatorView.backgroundColor = UIColor { t in
            t.userInterfaceStyle == .dark
                ? UIColor(red: 235/255, green: 235/255, blue: 245/255, alpha: 0.30)
                : UIColor(red: 60/255, green: 60/255, blue: 67/255, alpha: 0.25)
        }
        separatorView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separatorView)
        NSLayoutConstraint.activate([
            settingsButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            settingsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 32),
            settingsButton.heightAnchor.constraint(equalToConstant: 32),
            dismissCircleButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            dismissCircleButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            dismissCircleButton.widthAnchor.constraint(equalToConstant: 32),
            dismissCircleButton.heightAnchor.constraint(equalToConstant: 32),
            dismissArrowButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            dismissArrowButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            dismissArrowButton.widthAnchor.constraint(equalToConstant: 44),
            dismissArrowButton.heightAnchor.constraint(equalToConstant: 44),
            separatorView.trailingAnchor.constraint(equalTo: dismissArrowButton.leadingAnchor, constant: -6),
            separatorView.centerYAnchor.constraint(equalTo: centerYAnchor),
            separatorView.widthAnchor.constraint(equalToConstant: 0.5),
            separatorView.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    /// 候选栏：横向 UICollectionView（只渲染可见 cell，滚动/输入都顺，无死区）。
    private func setupMiddle() {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.showsHorizontalScrollIndicator = false
        cv.alwaysBounceHorizontal = true
        cv.backgroundColor = .clear
        cv.dataSource = self
        cv.delegate = self
        cv.register(CandidateCell.self, forCellWithReuseIdentifier: KeyboardTopBar.cellID)
        cv.translatesAutoresizingMaskIntoConstraints = false
        candidateCollection = cv
        addSubview(cv)

        pinyinLabel.font = .systemFont(ofSize: 12)
        pinyinLabel.textColor = KBColor.pinyin
        pinyinLabel.lineBreakMode = .byTruncatingTail
        pinyinLabel.isUserInteractionEnabled = false
        pinyinLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinyinLabel)

        pinyinTrailing = pinyinLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inputRightBlock)
        candidateTrailing = cv.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inputRightBlock)
        NSLayoutConstraint.activate([
            cv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            candidateTrailing,
            cv.centerYAnchor.constraint(equalTo: centerYAnchor),
            cv.heightAnchor.constraint(equalToConstant: 40),
            pinyinLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            pinyinTrailing,
            pinyinLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            pinyinLabel.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    func update(buffer: String, candidates: [String], translations: [String?], selectable: Bool) {
        let typing = !(buffer.isEmpty && candidates.isEmpty)
        let hasCandidates = !candidates.isEmpty
        candidatesSelectable = selectable
        settingsButton.isHidden = typing
        dismissCircleButton.isHidden = typing
        let hasBarContent = hasCandidates || !buffer.isEmpty
            || translations.contains(where: { !($0 ?? "").isEmpty })
        let showDismiss = typing && !hasBarContent
        dismissArrowButton.isHidden = !showDismiss
        separatorView.isHidden = !showDismiss
        let trailingInset: CGFloat = hasCandidates ? -8 : -inputRightBlock
        pinyinTrailing.constant = trailingInset
        candidateTrailing.constant = trailingInset
        // 拼音改为在输入框内以 composing(marked) 文本显示，候选栏不再显示拼音，只显示候选
        pinyinLabel.text = nil
        pinyinLabel.isHidden = true
        // UICollectionView 复用：只更新数据源并刷新，滚动时只渲染可见 cell → 不卡。
        candidatesData = candidates
        translationsData = translations
        candidateCollection.reloadData()
        candidateCollection.isHidden = candidates.isEmpty
    }

    @objc private func settingsTapped() { onSettings?() }
    @objc private func dismissTapped() { onDismiss?() }
    @objc private func circlePressed(_ btn: UIButton) { btn.backgroundColor = KBColor.pressedKey }
    @objc private func circleReleased(_ btn: UIButton) { btn.backgroundColor = KBColor.letterKey }
    @objc private func arrowPressed(_ btn: UIButton) { btn.backgroundColor = KBColor.pressedKey }
    @objc private func arrowReleased(_ btn: UIButton) { btn.backgroundColor = .clear }
}

extension KeyboardTopBar: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        candidatesData.count
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = cv.dequeueReusableCell(withReuseIdentifier: KeyboardTopBar.cellID, for: indexPath) as? CandidateCell else {
            return UICollectionViewCell()
        }
        let tr: String? = indexPath.item < translationsData.count ? translationsData[indexPath.item] : nil
        cell.configure(text: candidatesData[indexPath.item], translation: tr,
                       highlight: indexPath.item == 0)
        return cell
    }

    func collectionView(_ cv: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let text = candidatesData[indexPath.item]
        let tr: String = indexPath.item < translationsData.count ? (translationsData[indexPath.item] ?? "") : ""
        let tw = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 19)]).width
        let trw = tr.isEmpty ? 0 : (tr as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 11)]).width + 10
        return CGSize(width: ceil(tw + trw) + 34, height: 40) // 留足余量，避免译文被压成“…”
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        cv.deselectItem(at: indexPath, animated: false)
        guard candidatesSelectable else { return } // 英文态译文占位不可点
        KeyFeedback.shared.play()
        onCandidate?(indexPath.item)
    }
}

/// 候选 UICollectionViewCell（复用）：汉字 + 译文两 label，configure 只更新内容；按下整格变灰。
final class CandidateCell: UICollectionViewCell {
    private let hanzi = UILabel()
    private let trans = UILabel()
    private let inner = UIStackView()
    private var restingColor: UIColor = .clear
    private let bg = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 6
        contentView.backgroundColor = .clear
        hanzi.setContentHuggingPriority(.required, for: .horizontal)
        trans.font = .systemFont(ofSize: 11)
        trans.textColor = KBColor.translation
        trans.setContentHuggingPriority(.required, for: .horizontal)
        trans.setContentCompressionResistancePriority(.required, for: .horizontal) // 译文不被压缩/截断
        trans.isHidden = true
        inner.axis = .horizontal
        inner.isUserInteractionEnabled = false
        inner.alignment = .firstBaseline
        inner.spacing = 4
        inner.addArrangedSubview(hanzi)
        inner.addArrangedSubview(trans)
        inner.translatesAutoresizingMaskIntoConstraints = false
        // 首候选的白/灰底块：上下各内缩（更矮）、圆角更大（更圆）；置于文字下方
        bg.isUserInteractionEnabled = false
        bg.clipsToBounds = true
        bg.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bg)
        contentView.addSubview(inner)
        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bg.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            bg.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
            inner.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            inner.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            inner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { bg.backgroundColor = isHighlighted ? KBColor.pressedKey : restingColor }
    }

    func configure(text: String, translation: String?, highlight: Bool) {
        if highlight {
            // 字体一律常规、不加粗（首候选也不加粗，别擅自改字重）
            hanzi.attributedText = nil
            hanzi.text = text
            hanzi.font = .systemFont(ofSize: 19)
            hanzi.textColor = KBColor.candidateText
            restingColor = KBColor.letterKey     // 首候选：白底（字母键同色），无边框
            bg.layer.cornerRadius = 13            // 圆角更圆
        } else {
            hanzi.attributedText = nil
            hanzi.text = text
            hanzi.font = .systemFont(ofSize: 19)
            hanzi.textColor = KBColor.candidateText
            restingColor = .clear
            bg.layer.cornerRadius = 6
        }
        bg.backgroundColor = restingColor
        if let t = translation, !t.isEmpty { trans.text = t; trans.isHidden = false }
        else { trans.text = nil; trans.isHidden = true }
    }
}
